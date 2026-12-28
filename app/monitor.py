"""Read local Codex usage only. No network, prompt export, or Codex writes."""
from __future__ import annotations

import argparse
from collections import OrderedDict, deque
from contextlib import closing
import ctypes
import datetime as dt
import json
import os
from pathlib import Path
import re
import sqlite3
import time

from active_chat import ActiveChat, read_owner
from billing import BillingLedger

SPEED_MAX_AGE_MS = 5000
CLIENT_ACTIVITY_MAX_AGE_MS = 120_000
TOOL_ITEM_TYPES = (
    "commandexecution",
    "mcptoolcall",
    "extension",
    "imageview",
    "filechange",
    "websearch",
)
CATEGORY_ORDER = (
    "messages",
    "system_prompt",
    "system_tools",
    "subagents",
    "skills",
    "plugins",
)

RE_ENVELOPE_TYPE = re.compile(
    rb'"type"\s*:\s*"(session_meta|turn_context|compacted|event_msg|token_usage_record|world_state|response_item)"'
)
RE_PAYLOAD_TYPE = re.compile(rb'"payload"\s*:\s*\{\s*"type"\s*:\s*"([^"]+)"')
RE_ROLE = re.compile(rb'"role"\s*:\s*"(developer|user|assistant)"')
RE_TIMESTAMP = re.compile(rb'"timestamp"\s*:\s*"([^"]+)"')
RE_ASCII_SUB = re.compile(r'[\x00-\x7f]')


def stamp_ms(value):
    try:
        return dt.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp() * 1000
    except (TypeError, ValueError, AttributeError):
        return None


def estimate_text_tokens(text):
    if not text:
        return 0.0
    length = len(text)
    if text.isascii():
        return length / 4.0
    # Fast C-level ASCII count without Python per-char loop
    ascii_count = len(RE_ASCII_SUB.findall(text)) if length < 100_000 else len(text.encode("utf-8", "ignore"))
    if length >= 100_000:
        # UTF-8 bytes approx: ASCII=1 byte, CJK=3 bytes
        non_ascii_est = max(0, (ascii_count - length) / 2.0)
        ascii_est = max(0.0, length - non_ascii_est)
        return ascii_est / 4.0 + non_ascii_est / 1.5
    non_ascii_count = length - ascii_count
    return ascii_count / 4.0 + non_ascii_count / 1.5


def add_merged_interval(intervals, start_ms, end_ms):
    if end_ms <= start_ms or (end_ms - start_ms) > 3_600_000:
        return
    if not intervals:
        intervals.append((start_ms, end_ms))
        return
    # Fast path: chronological append or merge with last interval
    ls, le = intervals[-1]
    if start_ms > le:
        intervals.append((start_ms, end_ms))
        return
    if start_ms >= ls:
        if end_ms > le:
            intervals[-1] = (ls, end_ms)
        return
    # Rare out-of-order interval: insert and merge cleanly
    intervals.append((start_ms, end_ms))
    intervals.sort()
    merged = [intervals[0]]
    for s, e in intervals[1:]:
        ms, me = merged[-1]
        if s <= me:
            if e > me:
                merged[-1] = (ms, e)
        else:
            merged.append((s, e))
    intervals[:] = merged


def valid_usage(value):
    if not isinstance(value, dict):
        return None
    names = ("input_tokens", "cached_input_tokens", "output_tokens")
    if any(type(value.get(k)) is not int or value[k] < 0 for k in names):
        return None
    if value["cached_input_tokens"] > value["input_tokens"]:
        return None
    result = {k: value[k] for k in names}
    result["total_tokens"] = value["input_tokens"] + value["output_tokens"]
    written = value.get("cache_write_input_tokens", 0)
    if type(written) is not int or not 0 <= written <= value["input_tokens"] - value["cached_input_tokens"]:
        return None
    result["cache_write_input_tokens"] = written
    reasoning = value.get("reasoning_output_tokens")
    result["reasoning_output_tokens"] = (
        reasoning if type(reasoning) is int and 0 <= reasoning <= value["output_tokens"] else None
    )
    return result


def extract_item_text(item):
    parts = []
    content = item.get("content")
    if isinstance(content, list):
        for c in content:
            if isinstance(c, dict):
                t = c.get("text")
                if isinstance(t, str):
                    parts.append(t)
            elif isinstance(c, str):
                parts.append(c)
    elif isinstance(content, str):
        parts.append(content)
    return "".join(parts)


class UsageReader:
    def __init__(self, path, model=None, *, reasoning_effort=None, tail_bytes=None):
        self.path = Path(path)
        self.offset = 0
        self.partial = b""
        self.started = False
        self.model = model
        self.reasoning_effort = reasoning_effort
        self.window = None
        self.usage = None
        self.usage_ms = None
        self.pending_start = None
        self.speed = None
        self.speed_ms = None
        self.speed_duration_ms = None
        self.last_response_id = None
        self.last_record_ms = None
        self.running = None
        self.compacted = False
        self.error = None
        self.identity = None
        self.billing = BillingLedger()
        self.history_complete = False
        self.file_size = 0
        self.tail_bytes = tail_bytes
        self.last_event_ms = None

        # Active-window breakdown (reset on compaction)
        self.window_buckets = {cat: {} for cat in CATEGORY_ORDER}
        self.static_buckets = {cat: {} for cat in CATEGORY_ORDER}
        self.world_state_tokens = 0.0

        # Whole-session statistics (never reset on compaction)
        self.turn_ids = set()
        self.seen_step_ids = set()
        self.steps_count = 0
        self.tool_intervals = []
        self.pending_gen_items = []
        self.last_boundary_ms = None
        self.model_time_ms = 0.0
        self.ttft_sum_ms = 0.0
        self.ttft_count = 0
        self.last_ttft_ms = None
        self.speed_out_tokens = 0
        self.speed_dur_ms = 0.0
        self.peak_speed_tps = None
        self.last_speed_tps = None
        self.last_speed_output = None
        self.last_speed_ttft_ms = None
        self.recent_samples = deque(maxlen=20)
        self.streaming_active = False

        # Quota / rate limits
        self.rate_limits = None
        self.rate_limits_ms = None

    def reset_usage(self):
        self.usage = None
        self.usage_ms = None
        self.pending_start = None
        self.pending_gen_items = []
        self.speed = None
        self.speed_ms = None
        self.speed_duration_ms = None
        self.last_response_id = None
        self.last_record_ms = None

    def reset_window_buckets(self, keep_static=False):
        self.window_buckets = {cat: {} for cat in CATEGORY_ORDER}
        if keep_static:
            for cat in CATEGORY_ORDER:
                if self.static_buckets[cat]:
                    self.window_buckets[cat].update(self.static_buckets[cat])
        if self.world_state_tokens > 0:
            self.window_buckets["system_prompt"]["世界状态"] = self.world_state_tokens

    def add_window_tokens(self, cat, label, tokens, *, is_static=False):
        if tokens <= 0 or cat not in self.window_buckets:
            return
        bucket = self.window_buckets[cat]
        bucket[label] = bucket.get(label, 0.0) + tokens
        if is_static:
            sb = self.static_buckets[cat]
            sb[label] = sb.get(label, 0.0) + tokens

    def classify_window_item(self, item, *, is_static_pass=False):
        if not isinstance(item, dict):
            return
        itype = item.get("type")
        if itype == "additional_tools":
            tools = item.get("tools") or []
            for ns in tools:
                if not isinstance(ns, dict):
                    continue
                name = str(ns.get("name") or "tools")
                sub_tools = ns.get("tools") or []
                tok = estimate_text_tokens(json.dumps(ns, ensure_ascii=False))
                if name == "collaboration":
                    self.add_window_tokens("subagents", "协作与多智能体工具", tok, is_static=True)
                elif name.startswith("mcp__") or "plugin" in name.lower():
                    self.add_window_tokens("plugins", name, tok, is_static=True)
                else:
                    label = f"{name} ({len(sub_tools)})" if isinstance(sub_tools, list) and sub_tools else name
                    self.add_window_tokens("system_tools", label, tok, is_static=True)
            return

        if itype == "message":
            role = item.get("role")
            text = extract_item_text(item)
            if not text:
                text = json.dumps(item.get("content") or "", ensure_ascii=False)
            tok = estimate_text_tokens(text)
            if role == "developer":
                head = text[:600]
                if "<skills_instructions>" in head or "<skill>" in head:
                    self.add_window_tokens("skills", "技能目录与指令", tok, is_static=True)
                elif "<multi_agent_role>" in head or "<multi_agent_mode>" in head:
                    self.add_window_tokens("subagents", "多智能体角色与模式", tok, is_static=True)
                elif "<plugins_instructions>" in head:
                    self.add_window_tokens("plugins", "插件指令", tok, is_static=True)
                elif "<app-context>" in head:
                    self.add_window_tokens("system_prompt", "桌面应用上下文", tok, is_static=True)
                else:
                    self.add_window_tokens("system_prompt", "基础系统指令", tok, is_static=True)
            elif role == "user":
                if "<environment_context>" in text[:400]:
                    self.add_window_tokens("system_prompt", "工作区与环境上下文", tok, is_static=is_static_pass)
                else:
                    self.add_window_tokens("messages", "用户消息", tok)
            elif role == "assistant":
                self.add_window_tokens("messages", "助手回复", tok)
            return

        if itype in ("custom_tool_call", "custom_tool_call_output", "function_call", "function_call_output"):
            tok = estimate_text_tokens(json.dumps(item, ensure_ascii=False))
            self.add_window_tokens("messages", "工具调用与输出", tok)
        elif itype == "reasoning":
            tok = estimate_text_tokens(json.dumps(item, ensure_ascii=False))
            self.add_window_tokens("messages", "思考内容", tok)

    def set_window(self, value):
        if type(value) is int and value > 0:
            self.window = value

    def consume_fast_response_item(self, line):
        """Handle bulky response_item lines without full JSON decoding."""
        ts = None
        m_ts = RE_TIMESTAMP.search(line[:120])
        if m_ts:
            ts = stamp_ms(m_ts.group(1).decode("ascii", "ignore"))
            if ts is not None:
                self.last_event_ms = max(self.last_event_ms or ts, ts)

        m_pt = RE_PAYLOAD_TYPE.search(line[:260])
        if not m_pt:
            return False
        pt = m_pt.group(1)

        if pt in (b"custom_tool_call", b"custom_tool_call_output", b"function_call", b"function_call_output"):
            if ts is not None and pt in (b"custom_tool_call_output", b"function_call_output"):
                self.last_boundary_ms = max(self.last_boundary_ms or ts, ts)
            if self.tail_bytes is None:
                tok = max(1.0, (len(line) - 120) / 3.5)
                self.add_window_tokens("messages", "工具调用与输出", tok)
            return True

        if pt == b"reasoning":
            if self.tail_bytes is None:
                tok = max(1.0, (len(line) - 120) / 3.5)
                self.add_window_tokens("messages", "思考内容", tok)
            return True

        if pt == b"message":
            m_role = RE_ROLE.search(line[:320])
            if m_role:
                role = m_role.group(1)
                if role == b"assistant":
                    if self.tail_bytes is None:
                        tok = max(1.0, (len(line) - 120) / 3.5)
                        self.add_window_tokens("messages", "助手回复", tok)
                    return True
                if role == b"user" and len(line) > 4096 and b"<environment_context>" not in line[:600]:
                    if self.tail_bytes is None:
                        tok = max(1.0, (len(line) - 120) / 3.5)
                        self.add_window_tokens("messages", "用户消息", tok)
                    return True
        return False

    def consume(self, event):
        if not isinstance(event, dict):
            return
        kind = event.get("type")
        payload = event.get("payload")
        if not isinstance(payload, dict):
            return
        ts = stamp_ms(event.get("timestamp"))
        subkind = payload.get("type")
        if ts is not None:
            self.last_event_ms = max(self.last_event_ms or ts, ts)

        if kind == "session_meta":
            self.set_window(payload.get("context_window"))
            if self.tail_bytes is None:
                bi = (payload.get("base_instructions") or {}).get("text")
                if isinstance(bi, str) and bi and not self.window_buckets["system_prompt"].get("基础系统指令"):
                    self.static_buckets["system_prompt"]["基础系统指令"] = estimate_text_tokens(bi)
        elif kind == "world_state":
            if self.tail_bytes is None:
                tok = estimate_text_tokens(json.dumps(payload.get("state") or payload, ensure_ascii=False))
                self.world_state_tokens = tok
                self.window_buckets["system_prompt"]["世界状态"] = tok
        elif kind == "response_item":
            if self.tail_bytes is None:
                self.classify_window_item(payload)
            if subkind in ("custom_tool_call_output", "function_call_output") and ts is not None:
                self.last_boundary_ms = max(self.last_boundary_ms or ts, ts)
        elif kind == "turn_context":
            self.model = payload.get("model") or self.model
            effort = (
                payload.get("effort")
                or payload.get("reasoning_effort")
                or payload.get("model_reasoning_effort")
            )
            if isinstance(effort, str) and effort:
                self.reasoning_effort = effort
            turn_id = payload.get("turn_id")
            if isinstance(turn_id, str) and turn_id:
                self.turn_ids.add(turn_id)
            self.billing.context(payload)
        elif kind == "compacted" or subkind == "context_compacted":
            self.reset_usage()
            self.compacted = True
            if self.tail_bytes is None:
                rh = payload.get("replacement_history")
                if isinstance(rh, list) and rh:
                    self.static_buckets = {cat: {} for cat in CATEGORY_ORDER}
                    self.reset_window_buckets(keep_static=False)
                    for item in rh:
                        self.classify_window_item(item, is_static_pass=True)
                else:
                    self.reset_window_buckets(keep_static=True)
        elif kind == "event_msg" and subkind == "task_started":
            self.running = True
            self.pending_start = None
            self.pending_gen_items = []
            self.speed = self.speed_ms = self.speed_duration_ms = None
            self.set_window(payload.get("model_context_window"))
            turn_id = payload.get("turn_id")
            if isinstance(turn_id, str) and turn_id:
                self.turn_ids.add(turn_id)
            if ts is not None:
                self.last_boundary_ms = ts
        elif kind == "event_msg" and subkind in ("task_complete", "task_completed", "turn_aborted"):
            self.running = False
            self.pending_start = None
            self.pending_gen_items = []
            self.speed = self.speed_ms = self.speed_duration_ms = None
        elif kind == "event_msg" and subkind == "item_completed":
            item = payload.get("item") or {}
            itype = str(item.get("type", "")).lower()
            begin = payload.get("started_at_ms")
            end = payload.get("completed_at_ms")
            valid_span = (
                type(begin) in (int, float)
                and type(end) in (int, float)
                and end >= begin
            )

            if itype == "usermessage":
                if valid_span:
                    self.last_boundary_ms = end
                elif ts is not None:
                    self.last_boundary_ms = ts
                return

            if itype in TOOL_ITEM_TYPES:
                if self.tail_bytes is None and valid_span and end > begin:
                    add_merged_interval(self.tool_intervals, begin, end)
                boundary = end if valid_span else ts
                if boundary is not None:
                    self.last_boundary_ms = max(self.last_boundary_ms or boundary, boundary)
                return

            if itype not in ("reasoning", "agentmessage"):
                return

            is_final = (itype == "agentmessage" and item.get("phase") == "final_answer")
            if self.tail_bytes is not None and is_final:
                self.running = False
                self.pending_start = None
                self.speed = self.speed_ms = self.speed_duration_ms = None
                return

            if self.tail_bytes is not None and self.running is None:
                self.running = True

            # Capture timing BEFORE marking final_answer done in full reader!
            if (
                valid_span
                and end > begin
                and (self.last_record_ms is None or begin >= self.last_record_ms - 50)
            ):
                if self.tail_bytes is None:
                    self.pending_gen_items.append((begin, end))
                if not is_final:
                    self.pending_start = (
                        min(self.pending_start, begin)
                        if self.pending_start is not None
                        else begin
                    )

            if is_final:
                self.running = False
                self.pending_start = None
                self.speed = self.speed_ms = self.speed_duration_ms = None
        elif kind == "token_usage_record":
            usage = valid_usage(payload.get("usage"))
            if usage is not None and self.tail_bytes is None:
                self.billing.add(payload, usage, event.get("timestamp"))
            elif usage is None:
                self.billing.invalid_records += 1

            turn_id = payload.get("turn_id")
            if isinstance(turn_id, str) and turn_id:
                self.turn_ids.add(turn_id)

            response_id = payload.get("response_id")
            if usage is None or ts is None or (response_id and response_id == self.last_response_id):
                return

            if self.tail_bytes is None:
                if not response_id or response_id not in self.seen_step_ids:
                    if response_id:
                        self.seen_step_ids.add(response_id)
                    self.steps_count += 1

            if self.tail_bytes is None:
                self.speed = None
                self.speed_duration_ms = None
                gen_start = min(b for b, _ in self.pending_gen_items) if self.pending_gen_items else None
                ttft_ms = None
                if gen_start is not None:
                    if self.last_boundary_ms is not None:
                        gap = gen_start - self.last_boundary_ms
                        if 50 <= gap <= 300_000:
                            ttft_ms = gap
                            self.ttft_sum_ms += gap
                            self.ttft_count += 1
                            self.last_ttft_ms = gap
                    dur_ms = ts - gen_start
                    if 0 < dur_ms <= 3_600_000:
                        self.model_time_ms += dur_ms
                    if dur_ms >= 300 and usage["output_tokens"] >= 10:
                        tps = usage["output_tokens"] * 1000.0 / dur_ms
                        if 1.0 <= tps <= 500.0:
                            self.speed_out_tokens += usage["output_tokens"]
                            self.speed_dur_ms += dur_ms
                            if self.peak_speed_tps is None or tps > self.peak_speed_tps:
                                self.peak_speed_tps = tps
                            self.last_speed_tps = tps
                            self.last_speed_output = usage["output_tokens"]
                            self.last_speed_ttft_ms = ttft_ms
                            step_cache_pct = (
                                100.0 * usage["cached_input_tokens"] / usage["input_tokens"]
                                if usage["input_tokens"] > 0
                                else 0.0
                            )
                            self.recent_samples.append({
                                "tps": round(tps, 1),
                                "cache_pct": round(step_cache_pct, 1),
                                "output_tokens": usage["output_tokens"],
                                "ttft_ms": round(ttft_ms) if ttft_ms is not None else None,
                                "ts": ts,
                            })
                    # Also keep live ClientSpeed compatibility
                    if 100 <= dur_ms <= 3_600_000 and usage["output_tokens"] > 0 and self.pending_start is not None:
                        self.speed = usage["output_tokens"] * 1000.0 / (ts - self.pending_start)
                        self.speed_duration_ms = ts - self.pending_start
                        self.speed_ms = ts
                elif self.last_boundary_ms is not None:
                    gap = ts - self.last_boundary_ms
                    if 50 <= gap <= 300_000:
                        self.model_time_ms += gap
                self.pending_gen_items = []
                self.last_boundary_ms = ts
            else:
                if self.pending_start is not None:
                    elapsed = ts - self.pending_start
                    if 100 <= elapsed <= 3_600_000 and usage["output_tokens"] > 0:
                        self.speed = usage["output_tokens"] * 1000.0 / elapsed
                        self.speed_duration_ms = elapsed
                        self.speed_ms = ts
                if self.speed is None:
                    self.speed_ms = None

            self.pending_start = None
            self.last_response_id = response_id
            self.last_record_ms = ts
            self.usage, self.usage_ms = usage, ts
            self.compacted = False
        elif kind == "event_msg" and subkind == "token_count":
            info = payload.get("info") or {}
            self.set_window(info.get("model_context_window"))
            rl = payload.get("rate_limits")
            if isinstance(rl, dict) and (rl.get("primary") or rl.get("secondary")):
                if ts is None or self.rate_limits_ms is None or ts >= self.rate_limits_ms:
                    self.rate_limits = rl
                    self.rate_limits_ms = ts if ts is not None else time.time() * 1000
            usage = valid_usage(info.get("last_token_usage"))
            if usage is not None and ts is not None:
                if self.tail_bytes is None:
                    self.billing.add(info, usage, event.get("timestamp"), canonical=False)
                # token_count is often a delayed duplicate of token_usage_record.
                if usage != self.usage:
                    if self.tail_bytes is None:
                        self.speed = self.speed_ms = self.speed_duration_ms = None
                    self.usage, self.usage_ms = usage, ts
                elif self.usage_ms is None:
                    self.usage_ms = ts
                self.compacted = False

    def poll(self):
        try:
            stat = self.path.stat()
            identity = (stat.st_dev, stat.st_ino)
            if self.started and (stat.st_size < self.offset or identity != self.identity):
                self.__init__(self.path, self.model, reasoning_effort=self.reasoning_effort, tail_bytes=self.tail_bytes)
            self.identity = identity
            self.file_size = stat.st_size
            if self.started and stat.st_size == self.offset and not self.partial:
                self.error = None
                self.history_complete = True
                return
            with self.path.open("rb") as f:
                if not self.started:
                    self.offset = max(0, stat.st_size - self.tail_bytes) if self.tail_bytes else 0
                    self.started = True
                    if self.offset:
                        f.seek(self.offset)
                        f.readline()  # Skip first incomplete JSONL record.
                        self.offset = f.tell()
                f.seek(self.offset)
                # Read up to 32MB per chunk; loop inside poll only if tail_bytes is None and big?
                # Wait: keep bounded 64MB reads so 129MB loads cleanly in <=2 ticks or full pass!
                # Using 256MB cap for initial history or single 32MB chunk:
                data = f.read(self.tail_bytes or (256 * 1024 * 1024 if self.offset == 0 else 32 * 1024 * 1024))
                self.offset = f.tell()
            lines = (self.partial + data).split(b"\n")
            self.partial = lines.pop()
            for line in lines:
                if not line:
                    continue
                m = RE_ENVELOPE_TYPE.search(line[:300])
                if not m:
                    continue
                ev_type = m.group(1)
                if ev_type == b"response_item":
                    if self.consume_fast_response_item(line):
                        continue
                    if self.tail_bytes is not None:
                        continue
                try:
                    self.consume(json.loads(line))
                except (ValueError, UnicodeError, TypeError):
                    continue
            self.error = None
            self.history_complete = self.offset >= stat.st_size and not self.partial
        except (OSError, PermissionError):
            self.error = "无法读取该聊天的本地用量记录"

    def build_context_breakdown(self):
        usage = self.usage
        window = self.window
        if not usage or not window:
            return None
        total = usage["total_tokens"]
        raw_cat_totals = {}
        for cat in CATEGORY_ORDER:
            raw_cat_totals[cat] = sum(self.window_buckets[cat].values())
        raw_sum = sum(raw_cat_totals.values())

        calibrated = {}
        if raw_sum > 0 and total > 0:
            scale = total / raw_sum
            int_sum = 0
            largest_cat = max(CATEGORY_ORDER, key=lambda c: raw_cat_totals[c])
            for cat in CATEGORY_ORDER:
                val = int(round(raw_cat_totals[cat] * scale))
                calibrated[cat] = val
                int_sum += val
            diff = total - int_sum
            if diff != 0:
                calibrated[largest_cat] = max(0, calibrated[largest_cat] + diff)
        else:
            for cat in CATEGORY_ORDER:
                calibrated[cat] = total if cat == "messages" else 0

        categories = []
        for cat in CATEGORY_ORDER:
            cat_tokens = calibrated[cat]
            children = []
            raw_children = self.window_buckets[cat]
            raw_c_sum = raw_cat_totals[cat]
            if cat_tokens > 0 and raw_c_sum > 0 and raw_children:
                c_scale = cat_tokens / raw_c_sum
                c_items = []
                c_sum = 0
                for label, r_tok in sorted(raw_children.items(), key=lambda x: -x[1]):
                    v = int(round(r_tok * c_scale))
                    if v > 0:
                        c_items.append({"label": label, "tokens": v})
                        c_sum += v
                if c_items:
                    c_diff = cat_tokens - c_sum
                    if c_diff != 0:
                        c_items[0]["tokens"] = max(0, c_items[0]["tokens"] + c_diff)
                    children = c_items
            categories.append({
                "key": cat,
                "tokens": cat_tokens,
                "percent": round(100.0 * cat_tokens / window, 1) if window > 0 else 0.0,
                "children": children,
            })

        remaining_tokens = max(0, window - total)
        inp = usage["input_tokens"]
        cached = usage["cached_input_tokens"]
        new_inp = max(0, inp - cached)
        if inp > 0:
            cache_pct = round(100.0 * cached / inp, 1)
            new_pct = round(max(0.0, 100.0 - cache_pct), 1)
        else:
            cache_pct = 0.0
            new_pct = 0.0

        return {
            "categories": categories,
            "remaining_tokens": remaining_tokens,
            "remaining_percent": round(100.0 * remaining_tokens / window, 1) if window > 0 else 0.0,
            "cache_reuse_tokens": cached,
            "cache_reuse_percent": cache_pct,
            "new_input_tokens": new_inp,
            "new_input_percent": new_pct,
        }

    def build_session_stats(self, bill):
        recent = list(self.recent_samples)[-14:]
        recent_avg = (
            sum(s["tps"] for s in recent) / len(recent)
            if recent
            else None
        )
        avg_speed = (
            (self.speed_out_tokens * 1000.0 / self.speed_dur_ms)
            if self.speed_dur_ms > 0
            else None
        )
        avg_ttft = (
            (self.ttft_sum_ms / self.ttft_count)
            if self.ttft_count > 0
            else None
        )
        tool_time_ms = sum(e - s for s, e in self.tool_intervals)
        turns = len(self.turn_ids)
        steps = self.steps_count or bill["requests"]
        return {
            "turns": turns,
            "steps": steps,
            "model": self.model,
            "reasoning_effort": self.reasoning_effort,
            "total_tokens": bill["total_tokens"],
            "cost_usd": bill["cost_usd"],
            "known_cost_usd": bill["known_cost_usd"],
            "cost_partial": bill["partial"],
            "avg_speed_tps": round(avg_speed, 1) if avg_speed is not None else None,
            "peak_speed_tps": round(self.peak_speed_tps, 1) if self.peak_speed_tps is not None else None,
            "last_speed_tps": round(self.last_speed_tps, 1) if self.last_speed_tps is not None else None,
            "recent_avg_tps": round(recent_avg, 1) if recent_avg is not None else None,
            "recent_samples": recent,
            "last_output_tokens": (
                self.last_speed_output
                if self.last_speed_output is not None
                else (self.usage["output_tokens"] if self.usage else None)
            ),
            "last_ttft_ms": round(self.last_ttft_ms) if self.last_ttft_ms is not None else None,
            "avg_ttft_ms": round(avg_ttft) if avg_ttft is not None else None,
            "cache_hit_percent": round(bill["cache_hit_percent"], 1) if bill["cache_hit_percent"] is not None else None,
            "model_time_ms": round(self.model_time_ms),
            "tool_time_ms": round(tool_time_ms),
            "streaming": True,
        }

    def snapshot(self, now_ms=None):
        now_ms = now_ms if now_ms is not None else time.time() * 1000
        usage = self.usage
        total = usage["total_tokens"] if usage else None
        speed_fresh = self.speed_ms is not None and 0 <= now_ms - self.speed_ms <= SPEED_MAX_AGE_MS
        live_speed = self.speed if self.running is True and speed_fresh else None
        bill = self.billing.snapshot()
        return {
            "model": self.model,
            "window": self.window,
            "usage": usage,
            "percent": 100 * total / self.window if total is not None and self.window else None,
            "remaining": max(0, self.window - total) if total is not None and self.window else None,
            "cache_percent": (
                100 * usage["cached_input_tokens"] / usage["input_tokens"]
                if usage and usage["input_tokens"]
                else None
            ),
            "speed_tps": live_speed if live_speed is not None else self.last_speed_tps,
            "speed_kind": (
                "recent_response_estimate"
                if live_speed is not None
                else ("last_session_response" if self.last_speed_tps is not None else "unavailable")
            ),
            "speed_duration_ms": self.speed_duration_ms if live_speed is not None else None,
            "sampled_at_ms": self.usage_ms,
            "age_seconds": max(0, int((now_ms - self.usage_ms) / 1000)) if self.usage_ms else None,
            "running": self.running,
            "compacted": self.compacted,
            "error": self.error,
            "billing": bill,
            "context_breakdown": self.build_context_breakdown() if self.tail_bytes is None else None,
            "session_stats": self.build_session_stats(bill) if self.tail_bytes is None else None,
            "history_complete": self.history_complete,
            "history_progress": min(1, self.offset / self.file_size) if self.file_size else 1,
        }


def build_quota_snapshot(rate_limits, updated_at_ms, now_ms=None):
    if not isinstance(rate_limits, dict):
        return None
    now_s = (time.time() if now_ms is None else now_ms / 1000.0)

    def normalize_window(raw):
        if not isinstance(raw, dict):
            return None
        used = raw.get("used_percent")
        if used is None:
            return None
        try:
            used_f = float(used)
        except (TypeError, ValueError):
            return None
        resets_at = raw.get("resets_at")
        window_minutes = raw.get("window_minutes")
        if window_minutes is None:
            window_minutes = raw.get("window_duration_mins")
        expired = isinstance(resets_at, (int, float)) and now_s > resets_at
        effective_remaining = 100.0 if expired else max(0.0, min(100.0, 100.0 - used_f))
        return {
            "used_percent": round(used_f, 1),
            "remaining_percent": round(max(0.0, min(100.0, 100.0 - used_f)), 1),
            "effective_remaining_percent": round(effective_remaining, 1),
            "window_minutes": window_minutes,
            "resets_at": resets_at,
            "expired": expired,
        }

    primary = normalize_window(rate_limits.get("primary"))
    secondary = normalize_window(rate_limits.get("secondary"))
    if primary is None and secondary is None:
        return None
    display_pct = (
        primary["effective_remaining_percent"]
        if primary is not None
        else secondary["effective_remaining_percent"]
    )
    return {
        "display_percent": display_pct,
        "primary": primary,
        "secondary": secondary,
        "plan_type": rate_limits.get("plan_type"),
        "credits": rate_limits.get("credits"),
        "updated_at_ms": updated_at_ms,
    }


def seed_latest_rate_limits(home):
    """Scan the tail 128KB of the 3 most recent session files for quota info."""
    sessions_dir = home / "sessions"
    if not sessions_dir.exists():
        return None, None
    candidates = []
    try:
        for p in sessions_dir.rglob("*.jsonl"):
            try:
                candidates.append((p.stat().st_mtime, p))
            except OSError:
                continue
    except OSError:
        return None, None
    candidates.sort(key=lambda x: x[0], reverse=True)
    best_rl = None
    best_ms = None
    for _, path in candidates[:8]:
        try:
            with path.open("rb") as f:
                f.seek(0, os.SEEK_END)
                size = f.tell()
                start = max(0, size - 131072)
                f.seek(start)
                chunk = f.read()
            lines = chunk.split(b"\n")
            if start > 0 and lines:
                lines = lines[1:]
            for line in reversed(lines):
                if b'"rate_limits"' not in line:
                    continue
                try:
                    ev = json.loads(line)
                except (ValueError, UnicodeError, TypeError):
                    continue
                pl = ev.get("payload") or {}
                rl = pl.get("rate_limits")
                if isinstance(rl, dict) and (rl.get("primary") or rl.get("secondary")):
                    ts = stamp_ms(ev.get("timestamp")) or (path.stat().st_mtime * 1000)
                    if best_ms is None or ts > best_ms:
                        best_rl = rl
                        best_ms = ts
                    break
        except OSError:
            continue
    return best_rl, best_ms


class ClientSpeed:
    """Sum recent generation estimates for this desktop process's live turns."""
    def __init__(self, home):
        self.home = Path(home)
        self.pid = None
        self.readers = {}
        self.paths = {}
        self.next_catalog = 0
        self.catalog_ok = False
        self.members = set()

    def poll(self, follower, now_ms=None):
        now_ms = time.time() * 1000 if now_ms is None else now_ms
        if follower.pid != self.pid:
            self.pid = follower.pid
            self.readers.clear()
            self.paths.clear()
            self.members.clear()
            self.next_catalog = 0
            self.catalog_ok = False
        members = follower.client_threads
        now = time.monotonic()
        if self.pid and (now >= self.next_catalog or set(members) != self.members):
            try:
                paths = {}
                ids = list(members)
                with closing(sqlite3.connect((self.home / "state_5.sqlite").as_uri() + "?mode=ro", uri=True, timeout=0.2)) as con:
                    for i in range(0, len(ids), 500):
                        batch = ids[i:i + 500]
                        for tid, path in con.execute(
                            "SELECT id,rollout_path FROM threads WHERE id IN (" + ",".join("?" for _ in batch) + ")",
                            batch,
                        ):
                            if path and str(path).endswith(".jsonl"):
                                paths[tid] = path
                self.paths = paths
                self.members = set(members)
                self.catalog_ok = True
            except (sqlite3.Error, OSError):
                self.catalog_ok = False
            self.next_catalog = now + 2
        rates = []
        running = 0
        for tid in list(self.readers):
            if tid not in self.paths:
                del self.readers[tid]
        if self.pid and self.catalog_ok:
            for tid, path in self.paths.items():
                reader = self.readers.get(tid)
                if reader is None or reader.path != Path(path):
                    reader = self.readers[tid] = UsageReader(path, tail_bytes=2 * 1024 * 1024)
                reader.poll()
                joined = stamp_ms(members.get(tid))
                fresh = (
                    reader.last_event_ms is not None
                    and joined is not None
                    and reader.last_event_ms >= joined
                    and 0 <= now_ms - reader.last_event_ms <= CLIENT_ACTIVITY_MAX_AGE_MS
                )
                if reader.error or not reader.history_complete or reader.running is not True or not fresh:
                    continue
                running += 1
                if (
                    reader.speed is not None
                    and reader.speed > 0
                    and reader.speed_ms is not None
                    and reader.speed_ms >= joined
                ):
                    rates.append(reader.speed)
        return {
            "speed_tps": sum(rates) if rates else None,
            "running_count": running,
            "sampled_count": len(rates),
            "kind": "client_recent_response_sum" if rates else "unavailable",
        }


def parent_alive(pid):
    if not pid or os.name != "nt":
        return True
    kernel = ctypes.windll.kernel32
    kernel.OpenProcess.restype = ctypes.c_void_p
    kernel.GetExitCodeProcess.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_ulong)]
    kernel.CloseHandle.argtypes = [ctypes.c_void_p]
    handle = kernel.OpenProcess(0x1000, False, pid)
    if not handle:
        return False
    result = ctypes.c_ulong()
    try:
        return bool(kernel.GetExitCodeProcess(handle, ctypes.byref(result))) and result.value == 259
    finally:
        kernel.CloseHandle(handle)


def atomic_json(path, value):
    tmp = path.with_suffix(".tmp")
    try:
        tmp.write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, path)
        return True
    except OSError:
        return False


def sanitize_font_name(value):
    if not isinstance(value, str):
        return ""
    cleaned = re.sub(r'[\x00-\x1f"\'\\;,]', "", value).strip()
    return cleaned[:64]


def _pick_theme_font(fonts_dict):
    if not isinstance(fonts_dict, dict):
        return ""
    for key in ("sans", "ui", "body", "text", "fontFamily"):
        name = sanitize_font_name(fonts_dict.get(key))
        if name:
            return name
    return ""


def _parse_toml_fallback(text):
    desktop = {}
    light_fonts = {}
    dark_fonts = {}
    section = ""
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1].strip().lower()
            continue
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        v = v.strip().strip('"').strip("'")
        if section == "desktop":
            desktop[k] = v
        elif section == "desktop.appearancelightchrometheme.fonts":
            light_fonts[k] = v
        elif section == "desktop.appearancedarkchrometheme.fonts":
            dark_fonts[k] = v
    return desktop, light_fonts, dark_fonts


class CodexAppearanceReader:
    """Read-only mtime-cached reader for Codex Desktop font & font-size settings."""
    def __init__(self, home):
        self.home = Path(home)
        self.cfg_path = self.home / "config.toml"
        self.gs_path = self.home / ".codex-global-state.json"
        self.last_sig = None
        self.cached = None
        self.next_check = 0.0

    def _file_sig(self, path):
        try:
            st = path.stat()
            return (st.st_mtime_ns, st.st_size)
        except OSError:
            return None

    def poll(self):
        now = time.monotonic()
        if now < self.next_check and self.cached is not None:
            return self.cached
        self.next_check = now + 2.0
        sig = (self._file_sig(self.cfg_path), self._file_sig(self.gs_path))
        if sig == self.last_sig and self.cached is not None:
            return self.cached
        self.last_sig = sig

        sans_size = None
        code_size = None
        light_font = ""
        dark_font = ""

        if sig[0] is not None:
            try:
                raw_bytes = self.cfg_path.read_bytes()
                parsed_desktop = None
                parsed_light_fonts = None
                parsed_dark_fonts = None
                try:
                    import tomllib
                    data = tomllib.loads(raw_bytes.decode("utf-8", errors="replace"))
                    parsed_desktop = data.get("desktop") or {}
                    parsed_light_fonts = ((parsed_desktop.get("appearanceLightChromeTheme") or {}).get("fonts")) or {}
                    parsed_dark_fonts = ((parsed_desktop.get("appearanceDarkChromeTheme") or {}).get("fonts")) or {}
                except Exception:
                    parsed_desktop, parsed_light_fonts, parsed_dark_fonts = _parse_toml_fallback(
                        raw_bytes.decode("utf-8", errors="replace")
                    )

                raw_sans = parsed_desktop.get("sansFontSize")
                if raw_sans is not None:
                    try:
                        sans_size = float(raw_sans)
                    except (TypeError, ValueError):
                        pass
                raw_code = parsed_desktop.get("codeFontSize")
                if raw_code is not None:
                    try:
                        code_size = float(raw_code)
                    except (TypeError, ValueError):
                        pass
                common_font = sanitize_font_name(
                    parsed_desktop.get("sansFont") or parsed_desktop.get("uiFont") or ""
                )
                light_font = _pick_theme_font(parsed_light_fonts) or common_font
                dark_font = _pick_theme_font(parsed_dark_fonts) or common_font
            except OSError:
                pass

        if sans_size is None and sig[1] is not None:
            try:
                if sig[1][1] < 4 * 1024 * 1024:
                    gs = json.loads(self.gs_path.read_text(encoding="utf-8", errors="ignore"))
                    if isinstance(gs, dict):
                        for v in gs.values():
                            if not isinstance(v, dict):
                                continue
                            for k2, v2 in v.items():
                                if "appearance-analytics-snapshots" in k2 and isinstance(v2, list) and v2:
                                    fp = v2[-1].get("fingerprint") if isinstance(v2[-1], dict) else None
                                    if isinstance(fp, str):
                                        fp_obj = json.loads(fp)
                                        ui_px = fp_obj.get("uiFontSizePx")
                                        if isinstance(ui_px, (int, float)):
                                            sans_size = float(ui_px)
                                    break
            except (OSError, ValueError, TypeError):
                pass

        if sans_size is None:
            sans_size = 15.0
        sans_size = max(11.0, min(24.0, sans_size))
        if code_size is not None:
            code_size = max(10.0, min(22.0, code_size))

        self.cached = {
            "sans_font_size": round(sans_size, 1),
            "code_font_size": round(code_size, 1) if code_size is not None else None,
            "light_font_family": light_font,
            "dark_font_family": dark_font,
        }
        return self.cached


def run(args):
    home = Path(args.codex_home or os.environ.get("CODEX_HOME") or Path.home() / ".codex").resolve()
    runtime = Path(args.runtime).resolve()
    runtime.mkdir(parents=True, exist_ok=True)
    selected = None
    meta = None
    subagent_threads = []
    readers = OrderedDict()
    follower = ClientFollower = ActiveChat()
    client_speed = ClientSpeed(home)
    appearance_reader = CodexAppearanceReader(home)
    latest_rl, latest_rl_ms = seed_latest_rate_limits(home)
    next_meta = 0
    data_rev = 0
    last_payload_sig = None
    last_write_mono = 0.0
    while parent_alive(args.parent_pid):
        active = (
            {"thread_id": args.thread_id, "source": "diagnostic", "status": "following"}
            if args.once and args.thread_id
            else follower.poll(read_owner(runtime / "owner.json"))
        )
        requested = active["thread_id"]
        changed = requested != selected
        selected = requested
        if changed:
            meta = None
            subagent_threads = []
        now = time.monotonic()
        catalog_error = None
        if selected and (now >= next_meta or changed):
            try:
                with closing(sqlite3.connect((home / "state_5.sqlite").as_uri() + "?mode=ro", uri=True, timeout=0.2)) as con:
                    row = con.execute(
                        "SELECT id,COALESCE(NULLIF(name,''),title),rollout_path,model,reasoning_effort FROM threads WHERE id=?",
                        (selected,),
                    ).fetchone()
                    meta = (
                        dict(id=row[0], title=(row[1] or row[0])[:100], path=row[2], model=row[3], reasoning_effort=row[4])
                        if row
                        else None
                    )
                    sub_rows = con.execute(
                        "SELECT id,COALESCE(NULLIF(name,''),title),model,tokens_used FROM threads "
                        "WHERE attached_thread_parent_id=? ORDER BY recency_at_ms DESC LIMIT 4",
                        (selected,),
                    ).fetchall()
                    subagent_threads = [
                        {"id": r[0], "title": (r[1] or r[0])[:60], "model": r[2], "tokens_used": r[3] or 0}
                        for r in sub_rows
                    ]
            except (sqlite3.Error, OSError):
                catalog_error = "暂时无法读取当前聊天"
            next_meta = now + 5

        reader = None
        if meta and str(meta["path"]).endswith(".jsonl"):
            reader = readers.get(meta["path"])
            if reader is None:
                reader = UsageReader(meta["path"], meta.get("model"), reasoning_effort=meta.get("reasoning_effort"))
                readers[meta["path"]] = reader
            readers.move_to_end(meta["path"])
            while len(readers) > 8:
                readers.popitem(last=False)

        if reader:
            reader.poll()
            if reader.rate_limits is not None and (
                latest_rl_ms is None or (reader.rate_limits_ms or 0) >= latest_rl_ms
            ):
                latest_rl = reader.rate_limits
                latest_rl_ms = reader.rate_limits_ms
            state = reader.snapshot()
        else:
            state = {
                "usage": None,
                "billing": None,
                "context_breakdown": None,
                "session_stats": None,
                "history_complete": True,
                "error": "当前页面暂无本地聊天" if not selected else "等待当前聊天的用量记录",
            }

        now_ms = int(time.time() * 1000)
        state.update({
            "version": 3,
            "thread_id": selected,
            "title": meta["title"] if meta else "当前聊天",
            "heartbeat_ms": now_ms,
            "catalog_error": catalog_error,
            "binding": "automatic",
            "active_window": active,
            "client_speed": client_speed.poll(ClientFollower),
            "quota": build_quota_snapshot(latest_rl, latest_rl_ms, now_ms),
            "subagent_threads": subagent_threads,
            "codex_appearance": appearance_reader.poll(),
        })
        sig_obj = {k: v for k, v in state.items() if k not in ("heartbeat_ms", "age_seconds")}
        sig = json.dumps(sig_obj, ensure_ascii=False, sort_keys=True)
        now_mono = time.monotonic()
        if sig != last_payload_sig:
            data_rev += 1
            last_payload_sig = sig
            state["data_rev"] = data_rev
            atomic_json(runtime / "state.json", state)
            last_write_mono = now_mono
        else:
            state["data_rev"] = data_rev
            if args.once or (now_mono - last_write_mono) >= 2.5:
                atomic_json(runtime / "state.json", state)
                last_write_mono = now_mono
        if args.once:
            print(json.dumps({k: v for k, v in state.items() if k != "threads"}, ensure_ascii=True))
            return
        time.sleep(0.25 if (reader and reader.running is True) else 0.4)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--runtime", required=True)
    parser.add_argument("--thread-id", help="Only used with --once for diagnostics")
    parser.add_argument("--codex-home")
    parser.add_argument("--parent-pid", type=int)
    parser.add_argument("--once", action="store_true")
    run(parser.parse_args())
