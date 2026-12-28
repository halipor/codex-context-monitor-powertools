"""Clean launcher for CodexContextMonitor watcher.pyw (no LNK/VBS needed)."""
import os
import subprocess
import sys
import traceback


def main():
    app_dir = os.path.dirname(os.path.abspath(__file__))
    root_dir = os.path.dirname(app_dir)
    data_dir = os.path.join(root_dir, "data")
    try:
        # Note: Do NOT combine CREATE_NO_WINDOW with DETACHED_PROCESS; PowerShell exits silently.
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)
        py_watcher = os.path.join(app_dir, "watcher.pyw")
        exe_dir = os.path.dirname(os.path.abspath(sys.executable))
        pythonw = os.path.join(exe_dir, "pythonw.exe")
        if os.path.exists(py_watcher) and os.path.exists(pythonw):
            cmd = [pythonw, py_watcher]
        else:
            ps_watcher = os.path.join(app_dir, "Watch-Codex.ps1")
            ps_exe = os.path.join(
                os.environ.get("SystemRoot", r"C:\Windows"),
                "System32",
                "WindowsPowerShell",
                "v1.0",
                "powershell.exe",
            )
            if not os.path.exists(ps_exe):
                ps_exe = "powershell.exe"
            if not os.path.exists(ps_watcher):
                raise FileNotFoundError("Missing watcher script: " + ps_watcher)
            cmd = [
                ps_exe,
                "-NoLogo",
                "-NoProfile",
                "-NonInteractive",
                "-STA",
                "-ExecutionPolicy",
                "RemoteSigned",
                "-File",
                ps_watcher,
            ]
        subprocess.Popen(
            cmd,
            cwd=app_dir,
            creationflags=flags,
            close_fds=True,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return 0
    except Exception:
        try:
            os.makedirs(data_dir, exist_ok=True)
            with open(os.path.join(data_dir, "launch-error.txt"), "w", encoding="utf-8") as f:
                f.write(traceback.format_exc())
        except OSError:
            pass
        return 1


if __name__ == "__main__":
    sys.exit(main())
