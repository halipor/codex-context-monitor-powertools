"""Lightweight windowless watcher for CodexContextMonitor.

Stays idle in the background (~0% CPU, low RAM) and automatically starts
Overlay.ps1 whenever a Codex Desktop (ChatGPT.exe / Codex.exe) main window
appears, stopping it cleanly when Codex closes.
"""
from __future__ import annotations

import ctypes
from ctypes import wintypes as wt
import json
import os
import re
import subprocess
import sys
import time
import traceback

WATCHER_MUTEX_NAME = "Local\\CodexContextMonitor-watcher-v1"
OVERLAY_MUTEX_NAME = "Local\\CodexContextMonitor-v1"
ERROR_ALREADY_EXISTS = 183
SYNCHRONIZE = 0x00100000
PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
GW_OWNER = 4
CREATE_NO_WINDOW = 0x08000000

CODEX_PATH_RE = re.compile(r"OpenAI[.\\].*Codex|OpenAI\.Codex|[\\/]Codex[\\/]", re.IGNORECASE)

user32 = ctypes.windll.user32
kernel32 = ctypes.windll.kernel32

WNDENUMPROC = ctypes.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)

kernel32.CreateMutexW.argtypes = [wt.LPVOID, wt.BOOL, wt.LPCWSTR]
kernel32.CreateMutexW.restype = wt.HANDLE
kernel32.OpenMutexW.argtypes = [wt.DWORD, wt.BOOL, wt.LPCWSTR]
kernel32.OpenMutexW.restype = wt.HANDLE
kernel32.ReleaseMutex.argtypes = [wt.HANDLE]
kernel32.ReleaseMutex.restype = wt.BOOL
kernel32.CloseHandle.argtypes = [wt.HANDLE]
kernel32.CloseHandle.restype = wt.BOOL
kernel32.GetLastError.argtypes = []
kernel32.GetLastError.restype = wt.DWORD
kernel32.OpenProcess.argtypes = [wt.DWORD, wt.BOOL, wt.DWORD]
kernel32.OpenProcess.restype = wt.HANDLE
kernel32.QueryFullProcessImageNameW.argtypes = [wt.HANDLE, wt.DWORD, wt.LPWSTR, ctypes.POINTER(wt.DWORD)]
kernel32.QueryFullProcessImageNameW.restype = wt.BOOL

user32.EnumWindows.argtypes = [WNDENUMPROC, wt.LPARAM]
user32.EnumWindows.restype = wt.BOOL
user32.IsWindowVisible.argtypes = [wt.HWND]
user32.IsWindowVisible.restype = wt.BOOL
user32.GetWindow.argtypes = [wt.HWND, wt.UINT]
user32.GetWindow.restype = wt.HWND
user32.GetWindowThreadProcessId.argtypes = [wt.HWND, ctypes.POINTER(wt.DWORD)]
user32.GetWindowThreadProcessId.restype = wt.DWORD


def find_codex_window_pid():
    found = [None]

    def enum_cb(hwnd, _lparam):
        if not user32.IsWindowVisible(hwnd):
            return True
        if user32.GetWindow(hwnd, GW_OWNER):
            return True
        pid = wt.DWORD(0)
        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        if not pid.value:
            return True
        hproc = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, pid.value)
        if not hproc:
            return True
        try:
            buf = ctypes.create_unicode_buffer(1024)
            size = wt.DWORD(1024)
            if kernel32.QueryFullProcessImageNameW(hproc, 0, buf, ctypes.byref(size)):
                path = buf.value
                base = os.path.splitext(os.path.basename(path))[0].lower()
                if base in ("chatgpt", "codex") and CODEX_PATH_RE.search(path):
                    found[0] = int(pid.value)
                    return False
        finally:
            kernel32.CloseHandle(hproc)
        return True

    user32.EnumWindows(WNDENUMPROC(enum_cb), 0)
    return found[0]


def is_overlay_mutex_held():
    handle = kernel32.OpenMutexW(SYNCHRONIZE, False, OVERLAY_MUTEX_NAME)
    if handle:
        kernel32.CloseHandle(handle)
        return True
    return False


def get_powershell_exe():
    ps_exe = os.path.join(
        os.environ.get("SystemRoot", r"C:\Windows"),
        "System32",
        "WindowsPowerShell",
        "v1.0",
        "powershell.exe",
    )
    return ps_exe if os.path.exists(ps_exe) else "powershell.exe"


def start_overlay(app_dir):
    overlay_ps1 = os.path.join(app_dir, "Overlay.ps1")
    ps_exe = get_powershell_exe()
    # Note: Do NOT combine CREATE_NO_WINDOW with DETACHED_PROCESS; PowerShell exits silently.
    return subprocess.Popen(
        [
            ps_exe,
            "-NoLogo",
            "-NoProfile",
            "-NonInteractive",
            "-STA",
            "-ExecutionPolicy",
            "RemoteSigned",
            "-File",
            overlay_ps1,
        ],
        cwd=app_dir,
        creationflags=CREATE_NO_WINDOW,
        close_fds=True,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def write_watcher_state(state_path, codex_pid, overlay_pid):
    payload = {
        "watcher_pid": os.getpid(),
        "codex_pid": codex_pid,
        "overlay_pid": overlay_pid,
        "heartbeat_ms": int(time.time() * 1000),
        "mode": "python",
    }
    tmp_path = state_path + ".tmp"
    try:
        with open(tmp_path, "w", encoding="utf-8") as f:
            json.dump(payload, f, ensure_ascii=False)
        os.replace(tmp_path, state_path)
    except OSError:
        try:
            if os.path.exists(tmp_path):
                os.remove(tmp_path)
        except OSError:
            pass


def main():
    app_dir = os.path.dirname(os.path.abspath(__file__))
    root_dir = os.path.dirname(app_dir)
    data_dir = os.path.join(root_dir, "data")
    temp_dir = os.path.join(data_dir, "temp")
    os.makedirs(temp_dir, exist_ok=True)
    os.environ["PYTHONDONTWRITEBYTECODE"] = "1"
    os.environ["TEMP"] = temp_dir
    os.environ["TMP"] = temp_dir

    watch_stop = os.path.join(data_dir, "watcher-stop.request")
    overlay_stop = os.path.join(data_dir, "stop.request")
    state_path = os.path.join(data_dir, "watcher.json")
    error_path = os.path.join(data_dir, "watcher-error.txt")

    mutex = kernel32.CreateMutexW(None, True, WATCHER_MUTEX_NAME)
    if not mutex:
        return 1
    if kernel32.GetLastError() == ERROR_ALREADY_EXISTS:
        kernel32.CloseHandle(mutex)
        return 0

    for path in (watch_stop, overlay_stop):
        try:
            if os.path.exists(path):
                os.remove(path)
        except OSError:
            pass

    overlay_proc = None
    last_start_mono = 0.0
    last_status = None
    last_write_mono = 0.0
    last_error_log_mono = 0.0

    try:
        while True:
            try:
                if os.path.exists(watch_stop):
                    break

                codex_pid = find_codex_window_pid()
                alive = overlay_proc is not None and overlay_proc.poll() is None
                now_mono = time.monotonic()

                if codex_pid is not None:
                    if not alive and not is_overlay_mutex_held():
                        if (now_mono - last_start_mono) >= 3.0:
                            try:
                                if os.path.exists(overlay_stop):
                                    os.remove(overlay_stop)
                            except OSError:
                                pass
                            overlay_proc = start_overlay(app_dir)
                            last_start_mono = now_mono
                            alive = overlay_proc.poll() is None
                else:
                    if alive or is_overlay_mutex_held():
                        try:
                            with open(overlay_stop, "w", encoding="ascii") as f:
                                f.write("stop\n")
                        except OSError:
                            pass
                        if alive and overlay_proc is not None:
                            try:
                                overlay_proc.wait(timeout=3.0)
                            except subprocess.TimeoutExpired:
                                pass
                            alive = overlay_proc.poll() is None

                overlay_pid = int(overlay_proc.pid) if (alive and overlay_proc is not None) else None
                cur_status = (codex_pid, overlay_pid)
                if cur_status != last_status or (now_mono - last_write_mono) >= 10.0:
                    write_watcher_state(state_path, codex_pid, overlay_pid)
                    last_status = cur_status
                    last_write_mono = now_mono

                # Sleep 1.5s total in 0.5s slices so watcher-stop.request responds promptly
                for _ in range(3):
                    time.sleep(0.5)
                    if os.path.exists(watch_stop):
                        break
            except Exception:
                now_err = time.monotonic()
                if (now_err - last_error_log_mono) >= 30.0:
                    last_error_log_mono = now_err
                    try:
                        with open(error_path, "w", encoding="utf-8") as f:
                            f.write(traceback.format_exc())
                    except OSError:
                        pass
                for _ in range(6):
                    time.sleep(0.5)
                    if os.path.exists(watch_stop):
                        break
    finally:
        if overlay_proc is not None and overlay_proc.poll() is None:
            try:
                with open(overlay_stop, "w", encoding="ascii") as f:
                    f.write("stop\n")
            except OSError:
                pass
            try:
                overlay_proc.wait(timeout=3.0)
            except subprocess.TimeoutExpired:
                pass
        try:
            kernel32.ReleaseMutex(mutex)
        except Exception:
            pass
        try:
            kernel32.CloseHandle(mutex)
        except Exception:
            pass

    return 0


if __name__ == "__main__":
    sys.exit(main())
