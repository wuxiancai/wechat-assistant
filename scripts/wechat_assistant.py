"""wx-cli 之上的本地只读微信消息助手。"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
from typing import Iterable
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen
import uuid
from zoneinfo import ZoneInfo

APP_NAME = "wechat-assistant"
SCHEMA_VERSION = 1
DEFAULT_BASE_URL = "http://127.0.0.1:9100"
DEFAULT_RETENTION_DAYS = 7
DEFAULT_RECONCILE_SECONDS = 60
MAX_PAGE = 500
LOCAL_TZ = ZoneInfo("Asia/Shanghai")

TYPE_LABELS = {
    1: "text",
    3: "image",
    34: "voice",
    42: "card",
    43: "video",
    47: "emoji",
    48: "location",
    49: "app",
    10000: "system",
    10002: "revoke",
}


class AssistantError(Exception):
    pass


@dataclass(frozen=True)
class Backend:
    base_url: str
    account: str
    account_name: str
    ready: bool


def state_root():
    override = os.environ.get("WECHAT_ASSISTANT_STATE")
    if override:
        return Path(override).expanduser().resolve()
    return Path.home() / "Library/Application Support/wechat-assistant"


def account_dir(account):
    safe = re.sub(r"[^A-Za-z0-9_.-]+", "_", account).strip("._")
    if not safe:
        safe = sha256(account.encode()).hexdigest()[:16]
    return state_root() / "accounts" / safe


def ensure_private_dir(path):
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        path.chmod(0o700)
    except OSError:
        pass


def atomic_json(path, value):
    ensure_private_dir(path.parent)
    temp = path.with_name(path.name + ".tmp-" + uuid.uuid4().hex)
    try:
        with temp.open("w", encoding="utf-8") as stream:
            json.dump(value, stream, ensure_ascii=False, separators=(",", ":"))
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        temp.chmod(0o600)
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def run_cli(args, timeout=45):
    try:
        return subprocess.run(
            ["wx-cli", *args],
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except FileNotFoundError:
        raise AssistantError("未找到 wx-cli，请先安装并确认 PATH。") from None
    except subprocess.TimeoutExpired:
        raise AssistantError("wx-cli 命令超时。") from None


def server_status():
    result = run_cli(["server", "status", "--format", "json"])
    if result.returncode:
        detail = result.stderr.strip() or result.stdout.strip()
        raise AssistantError(f"读取 wx-cli 服务状态失败：{detail}")
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError:
        raise AssistantError("wx-cli 服务状态不是有效 JSON。") from None


def backend_from_status(status):
    account = status.get("current_account") or {}
    return Backend(
        base_url=status.get("base_url") or DEFAULT_BASE_URL,
        account=account.get("wxid") or "",
        account_name=account.get("name") or "",
        ready=bool(status.get("ready")),
    )


def ensure_backend(start=True, timeout=30, poll_ms=1000):
    status = server_status()
    backend = backend_from_status(status)
    if backend.ready and backend.account:
        return backend
    if not start:
        raise AssistantError("wx-cli 服务未就绪；请运行 `wx-cli server run`。")
    result = run_cli(["server", "run", "--poll-ms", str(poll_ms)], timeout=45)
    if result.returncode:
        detail = result.stderr.strip() or result.stdout.strip()
        raise AssistantError(f"启动 wx-cli 服务失败：{detail}")
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        backend = backend_from_status(server_status())
        if backend.ready and backend.account:
            return backend
        time.sleep(0.25)
    raise AssistantError("wx-cli 服务启动后未在限定时间内就绪。")


def request_json(base_url, path, params=None, token=None, timeout=30):
    query = urlencode(params or {})
    url = base_url.rstrip("/") + path
    if query:
        url += "?" + query
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = Request(url, headers=headers)
    try:
        with urlopen(request, timeout=timeout) as response:
            return json.loads(response.read().decode("utf-8"))
    except HTTPError as error:
        detail = error.read().decode("utf-8", "replace")
        raise AssistantError(f"wx-cli HTTP {error.code}: {detail}") from None
    except URLError as error:
        raise AssistantError(f"无法连接 wx-cli 服务：{error.reason}") from None
    except json.JSONDecodeError:
        raise AssistantError("wx-cli 返回了无效 JSON。") from None


def fetch_timeline_page(
    backend,
    *,
    since,
    until="now",
    limit=MAX_PAGE,
    offset=0,
    order="asc",
    token=None,
    chat_type=None,
    msg_type=None,
):
    params = {
        "since": str(since),
        "until": str(until),
        "limit": str(limit),
        "offset": str(offset),
        "order": order,
    }
    if chat_type:
        params["chat_type"] = chat_type
    if msg_type:
        params["type"] = str(msg_type)
    return request_json(
        backend.base_url,
        "/api/v1/timeline",
        params=params,
        token=token,
    )


def parse_time(value, *, default=None):
    if value is None:
        return default
    text = str(value).strip()
    if not text:
        return default
    lowered = text.casefold()
    now = datetime.now(LOCAL_TZ)
    if lowered == "now":
        return int(now.timestamp())
    if lowered == "today":
        return int(now.replace(hour=0, minute=0, second=0, microsecond=0).timestamp())
    if lowered == "yesterday":
        start = now.replace(hour=0, minute=0, second=0, microsecond=0) - timedelta(days=1)
        return int(start.timestamp())
    if re.fullmatch(r"[0-9]+", text):
        return int(text)
    match = re.fullmatch(r"([0-9]+)([smhdw])", text)
    if match:
        amount = int(match.group(1))
        unit = {"s": 1, "m": 60, "h": 3600, "d": 86400, "w": 604800}[match.group(2)]
        return int(datetime.now(timezone.utc).timestamp()) - amount * unit
    try:
        parsed = datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        raise AssistantError("时间格式无效，请使用 Unix 秒或 30m/12h/7d。") from None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=LOCAL_TZ)
    return int(parsed.timestamp())


def iso_time(timestamp):
    return datetime.fromtimestamp(timestamp, LOCAL_TZ).isoformat(timespec="seconds")


def event_type_label(raw_type):
    return TYPE_LABELS.get(int(raw_type or 0), f"type_{int(raw_type or 0)}")


def normalize_message(raw, account, source, anchor_sort_seq=None, observed_at=None):
    talker = str(raw.get("talker") or "")
    sender = str(raw.get("sender") or "")
    create_time = int(raw.get("create_time") or 0)
    sort_seq = int(raw.get("sort_seq") or 0)
    server_id = int(raw.get("server_id") or 0)
    msg_type = int(raw.get("msg_type") or 0)
    sub_type = int(raw.get("sub_type") or 0)
    text = str(raw.get("snippet") or "")
    direction = str(raw.get("direction") or "unknown")
    stable = [
        account,
        talker,
        str(server_id),
        str(sort_seq),
        str(create_time),
        str(msg_type),
        str(sub_type),
        sender,
        text,
    ]
    event_id = sha256("\x1f".join(stable).encode()).hexdigest()
    return {
        "schema_version": SCHEMA_VERSION,
        "event_id": event_id,
        "account": account,
        "talker": talker,
        "talker_name": str(raw.get("talker_display_name") or talker),
        "chat_type": "group" if talker.endswith("@chatroom") else "private",
        "sender": sender,
        "sender_name": str(raw.get("sender_display_name") or sender),
        "direction": direction,
        "server_id": server_id,
        "sort_seq": sort_seq,
        "anchor_sort_seq": int(anchor_sort_seq or 0),
        "create_time": create_time,
        "create_time_iso": iso_time(create_time) if create_time else "",
        "observed_at": iso_time(observed_at or int(time.time())),
        "msg_type": msg_type,
        "type": event_type_label(msg_type),
        "sub_type": sub_type,
        "status": int(raw.get("status") or 0),
        "text": text,
        "source": source,
    }


def event_text(event):
    stamp = datetime.fromtimestamp(event["create_time"], LOCAL_TZ).strftime("%m-%d %H:%M:%S")
    if event["chat_type"] == "group":
        sender = "我" if event["direction"] == "outgoing" else event["sender_name"]
        return f"{stamp}  [群「{event['talker_name']}」] {sender}: {event['text']}"
    arrow = ">>" if event["direction"] == "outgoing" else "<<" if event["direction"] == "incoming" else "--"
    return f"{stamp}  [{event['talker_name']}] {arrow} {event['text']}"


def emit_events(events, output):
    for event in events:
        if output == "jsonl":
            print(json.dumps(event, ensure_ascii=False, separators=(",", ":")), flush=True)
        elif output == "text":
            print(event_text(event), flush=True)


class EventStore:
    def __init__(self, account, retention_days=DEFAULT_RETENTION_DAYS):
        self.account = account
        self.root = account_dir(account)
        self.events_path = self.root / "events.jsonl"
        self.state_path = self.root / "state.json"
        self.retention_days = retention_days
        ensure_private_dir(self.root)
        self.retention_seconds = max(1, int(retention_days)) * 86400

    def load_state(self):
        if not self.state_path.exists():
            return {}
        try:
            value = json.loads(self.state_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            raise AssistantError("助手状态文件损坏；请先运行 `events` 检查或清理状态。") from None
        if value.get("schema_version") != SCHEMA_VERSION:
            raise AssistantError("助手状态版本不受支持。")
        if value.get("account") != self.account:
            raise AssistantError("助手状态账号与当前账号不一致。")
        return value

    def save_state(
        self,
        last_create_time,
        talker_seq,
        last_event_id=None,
        last_reconciled_time=0,
    ):
        value = {
            "schema_version": SCHEMA_VERSION,
            "account": self.account,
            "last_create_time": int(last_create_time or 0),
            "last_reconciled_time": int(last_reconciled_time or 0),
            "talker_seq": {str(k): int(v) for k, v in (talker_seq or {}).items()},
            "last_event_id": last_event_id or "",
            "updated_at": iso_time(int(time.time())),
        }
        atomic_json(self.state_path, value)

    def append(self, events):
        if not events:
            return
        ensure_private_dir(self.root)
        with self.events_path.open("a", encoding="utf-8") as stream:
            for event in events:
                stream.write(json.dumps(event, ensure_ascii=False, separators=(",", ":")) + "\n")
            stream.flush()
            os.fsync(stream.fileno())
        self.events_path.chmod(0o600)

    def load_events(self, since=None, limit=None):
        if not self.events_path.exists():
            return []
        values = []
        try:
            with self.events_path.open("r", encoding="utf-8") as stream:
                for line in stream:
                    if not line.strip():
                        continue
                    try:
                        event = json.loads(line)
                    except json.JSONDecodeError:
                        continue
                    if since and int(event.get("create_time") or 0) < since:
                        continue
                    values.append(event)
        except OSError:
            raise AssistantError("读取助手事件日志失败。") from None
        if limit is not None:
            values = values[-limit:]
        return values

    def prune(self, now=None):
        cutoff = int(now or time.time()) - self.retention_seconds
        events = self.load_events(since=cutoff)
        temp = self.events_path.with_name(self.events_path.name + ".tmp-" + uuid.uuid4().hex)
        ensure_private_dir(self.root)
        try:
            with temp.open("w", encoding="utf-8") as stream:
                for event in events:
                    stream.write(json.dumps(event, ensure_ascii=False, separators=(",", ":")) + "\n")
                stream.flush()
                os.fsync(stream.fileno())
            temp.chmod(0o600)
            os.replace(temp, self.events_path)
        finally:
            temp.unlink(missing_ok=True)
        return len(events)

    def seen_ids(self, since):
        return {event.get("event_id") for event in self.load_events(since=since)}


class Committer:
    def __init__(self, store, output):
        self.store = store
        self.output = output
        self.state = store.load_state()
        self.last_create_time = int(self.state.get("last_create_time") or 0)
        self.last_reconciled_time = int(self.state.get("last_reconciled_time") or 0)
        self.talker_seq = {
            str(k): int(v) for k, v in (self.state.get("talker_seq") or {}).items()
        }
        self.last_event_id = self.state.get("last_event_id") or ""
        since = max(0, self.last_create_time - DEFAULT_RECONCILE_SECONDS)
        self.seen = {value for value in self.store.seen_ids(since) if value}

    def initialize(self, start_time):
        if not self.last_create_time:
            self.last_create_time = int(start_time)
            self.store.save_state(
                self.last_create_time,
                self.talker_seq,
                last_reconciled_time=self.last_reconciled_time,
            )

    def commit(self, events):
        fresh = []
        for event in events:
            event_id = event.get("event_id")
            if not event_id or event_id in self.seen:
                continue
            self.seen.add(event_id)
            fresh.append(event)
        if not fresh:
            return []
        self.store.append(fresh)
        for event in fresh:
            self.last_create_time = max(
                self.last_create_time, int(event.get("create_time") or 0)
            )
            talker = str(event.get("talker") or "")
            seq = int(event.get("anchor_sort_seq") or event.get("sort_seq") or 0)
            if talker and seq:
                self.talker_seq[talker] = max(self.talker_seq.get(talker, 0), seq)
            self.last_event_id = event["event_id"]
        self.store.save_state(
            self.last_create_time,
            self.talker_seq,
            self.last_event_id,
            self.last_reconciled_time,
        )
        emit_events(fresh, self.output)
        return fresh

    def mark_reconciled(self, timestamp):
        timestamp = int(timestamp or 0)
        if timestamp <= self.last_reconciled_time:
            return
        self.last_reconciled_time = timestamp
        self.store.save_state(
            self.last_create_time,
            self.talker_seq,
            self.last_event_id,
            self.last_reconciled_time,
        )


def catch_up(
    backend,
    committer,
    token=None,
    since=None,
    until="now",
    chat_type=None,
    overlap=DEFAULT_RECONCILE_SECONDS,
):
    watermark = max(committer.last_create_time, committer.last_reconciled_time)
    start = int(since if since is not None else max(0, watermark - overlap))
    offset = 0
    committed = 0
    while True:
        page = fetch_timeline_page(
            backend,
            since=start,
            until=until,
            limit=MAX_PAGE,
            offset=offset,
            order="asc",
            token=token,
            chat_type=chat_type,
        )
        items = page.get("items") or []
        events = [
            normalize_message(item, backend.account, "timeline")
            for item in items
        ]
        committed += len(committer.commit(events))
        paging = page.get("paging") or {}
        if not paging.get("has_more"):
            break
        next_offset = offset + len(items)
        if next_offset <= offset or not items:
            break
        offset = next_offset
    until_ts = parse_time(until, default=int(time.time()))
    committer.mark_reconciled(until_ts)
    return committed


def parse_sse_stream(lines):
    event_name = ""
    data_lines = []
    for raw in lines:
        if isinstance(raw, bytes):
            line = raw.decode("utf-8", "replace")
        else:
            line = raw
        line = line.rstrip("\r\n")
        if not line:
            if data_lines:
                payload = "\n".join(data_lines)
                try:
                    yield event_name or "message", json.loads(payload)
                except json.JSONDecodeError:
                    pass
            event_name = ""
            data_lines = []
            continue
        if line.startswith(":"):
            continue
        if line.startswith("event:"):
            event_name = line[6:].strip()
        elif line.startswith("data:"):
            data_lines.append(line[5:].lstrip())


def iter_sse(backend, token=None, timeout=90):
    headers = {"Accept": "text/event-stream"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = Request(backend.base_url.rstrip("/") + "/api/v1/events", headers=headers)
    try:
        response = urlopen(request, timeout=timeout)
    except HTTPError as error:
        detail = error.read().decode("utf-8", "replace")
        raise AssistantError(f"连接 SSE 失败：HTTP {error.code} {detail}") from None
    except URLError as error:
        raise AssistantError(f"连接 SSE 失败：{error.reason}") from None
    with response:
        yield from parse_sse_stream(response)


def follow_forever(
    backend,
    committer,
    token=None,
    chat_type=None,
    reconcile_seconds=DEFAULT_RECONCILE_SECONDS,
):
    delay = 1
    while True:
        try:
            catch_up(
                backend,
                committer,
                token=token,
                chat_type=chat_type,
                overlap=reconcile_seconds,
            )
            delay = 1
            for event_name, payload in iter_sse(backend, token=token):
                if event_name == "heartbeat":
                    catch_up(
                        backend,
                        committer,
                        token=token,
                        chat_type=chat_type,
                        overlap=reconcile_seconds,
                    )
                    continue
                if event_name != "message":
                    continue
                raw_items = payload.get("messages") or []
                anchor = payload.get("anchor_sort_seq")
                events = [
                    normalize_message(
                        item,
                        backend.account,
                        "sse",
                        anchor_sort_seq=anchor,
                    )
                    for item in raw_items
                ]
                committer.commit(events)
        except KeyboardInterrupt:
            raise
        except (AssistantError, OSError, TimeoutError) as error:
            print(f"[{APP_NAME}] {iso_time(int(time.time()))} 连接中断：{error}", file=sys.stderr)
            time.sleep(delay)
            delay = min(delay * 2, 30)


def read_backend(args):
    if getattr(args, "base_url", None):
        account = getattr(args, "account", None)
        if not account:
            raise AssistantError("指定 --base-url 时必须同时提供 --account。")
        return Backend(args.base_url.rstrip("/"), account, "", True)
    return ensure_backend(start=not getattr(args, "no_start", False))


def resolve_account(args):
    if getattr(args, "account", None):
        return args.account
    status = server_status()
    account = (status.get("current_account") or {}).get("wxid")
    if account:
        return account
    result = run_cli(["status"])
    if result.returncode:
        detail = result.stderr.strip() or result.stdout.strip()
        raise AssistantError(f"读取 wx-cli 账号状态失败：{detail}")
    keyed = []
    for line in result.stdout.splitlines():
        if "key ✅" not in line:
            continue
        fields = line.strip().split()
        if fields:
            keyed.append(fields[0])
    if len(keyed) == 1:
        return keyed[0]
    if not keyed:
        raise AssistantError("wx-cli 中没有可用密钥账号。")
    raise AssistantError("多个账号可用，请通过 --account 指定。")


def command_status(args):
    status = server_status()
    backend = backend_from_status(status)
    value = {
        "wx_cli": status.get("cli_version"),
        "server": status.get("status"),
        "ready": status.get("ready"),
        "base_url": status.get("base_url"),
        "account": backend.account,
        "account_name": backend.account_name,
    }
    if backend.account:
        store = EventStore(backend.account)
        state = store.load_state()
        events = store.load_events()
        value.update(
            {
                "state_dir": str(store.root),
                "event_count": len(events),
                "last_event": state.get("updated_at") if state else None,
                "last_create_time": state.get("last_create_time") if state else None,
                "last_reconciled_time": state.get("last_reconciled_time") if state else None,
            }
        )
    print(json.dumps(value, ensure_ascii=False, indent=2))


def command_snapshot(args):
    backend = read_backend(args)
    since = parse_time(args.since, default=int(time.time()) - 86400)
    until = parse_time(args.until, default=int(time.time()))
    page = fetch_timeline_page(
        backend,
        since=since,
        until=until,
        limit=args.limit,
        offset=args.offset,
        order=args.order,
        token=args.token,
        chat_type=args.chat_type,
        msg_type=args.msg_type,
    )
    events = [
        normalize_message(item, backend.account, "timeline")
        for item in (page.get("items") or [])
    ]
    if args.save:
        store = EventStore(backend.account, args.retention_days)
        committer = Committer(store, args.format)
        committer.initialize(since)
        committer.commit(events)
    else:
        emit_events(events, args.format)
    print(
        json.dumps(
            {"events": len(events), "paging": page.get("paging") or {}},
            ensure_ascii=False,
        ),
        file=sys.stderr,
    )


def command_follow(args):
    backend = read_backend(args)
    store = EventStore(backend.account, args.retention_days)
    store.prune()
    committer = Committer(store, args.format)
    start = int(time.time()) if args.backfill in (None, "0") else parse_time(args.backfill)
    committer.initialize(start)
    if args.once:
        catch_up(
            backend,
            committer,
            token=args.token,
            chat_type=args.chat_type,
            overlap=args.reconcile_seconds,
        )
        return
    follow_forever(
        backend,
        committer,
        token=args.token,
        chat_type=args.chat_type,
        reconcile_seconds=args.reconcile_seconds,
    )


def command_events(args):
    account = resolve_account(args)
    store = EventStore(account, args.retention_days)
    since = parse_time(args.since)
    values = store.load_events(since=since, limit=args.limit)
    if args.talker:
        needle = args.talker.casefold()
        values = [
            event
            for event in values
            if needle in str(event.get("talker") or "").casefold()
            or needle in str(event.get("talker_name") or "").casefold()
        ]
    if args.chat_type:
        values = [event for event in values if event.get("chat_type") == args.chat_type]
    if args.direction:
        values = [event for event in values if event.get("direction") == args.direction]
    if args.msg_type:
        wanted = event_type_label(args.msg_type) if str(args.msg_type).isdigit() else args.msg_type
        values = [event for event in values if event.get("type") == wanted]
    emit_events(values, args.format)


def command_clear(args):
    if not args.yes:
        raise AssistantError("清理助手本地数据需要 --yes。不会删除微信或 wx-cli 数据。")
    account = resolve_account(args)
    root = account_dir(account)
    if root.exists():
        for child in sorted(root.rglob("*"), key=lambda item: len(item.parts), reverse=True):
            if child.is_symlink():
                child.unlink()
            elif child.is_file():
                child.unlink()
            elif child.is_dir():
                child.rmdir()
        root.rmdir()
    print(json.dumps({"cleared": str(root), "account": account}, ensure_ascii=False))


def build_parser():
    parser = argparse.ArgumentParser(
        prog=APP_NAME,
        description=__doc__,
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    status = subparsers.add_parser("status", help="查看 wx-cli 与助手状态")
    status.set_defaults(func=command_status)

    common_server = argparse.ArgumentParser(add_help=False)
    common_server.add_argument("--base-url", help="覆盖 wx-cli 服务地址")
    common_server.add_argument("--account", help="与 --base-url 一起使用时指定账号")
    common_server.add_argument("--token", help="服务 Bearer token")
    common_server.add_argument("--no-start", action="store_true", help="不自动启动服务")

    snapshot = subparsers.add_parser("snapshot", parents=[common_server], help="跨会话读取时间范围")
    snapshot.add_argument("--since", default="24h")
    snapshot.add_argument("--until", default="now")
    snapshot.add_argument("--limit", type=int, default=100)
    snapshot.add_argument("--offset", type=int, default=0)
    snapshot.add_argument("--order", choices=("asc", "desc"), default="asc")
    snapshot.add_argument("--chat-type", choices=("private", "group"))
    snapshot.add_argument("--msg-type")
    snapshot.add_argument("--format", choices=("jsonl", "text"), default="jsonl")
    snapshot.add_argument("--save", action="store_true")
    snapshot.add_argument("--retention-days", type=int, default=DEFAULT_RETENTION_DAYS)
    snapshot.set_defaults(func=command_snapshot)

    follow = subparsers.add_parser("follow", parents=[common_server], help="实时读取并保存新消息")
    follow.add_argument("--backfill", default=None, help="首次保存时回补多久，默认从现在开始")
    follow.add_argument("--reconcile-seconds", type=int, default=DEFAULT_RECONCILE_SECONDS)
    follow.add_argument("--chat-type", choices=("private", "group"))
    follow.add_argument("--retention-days", type=int, default=DEFAULT_RETENTION_DAYS)
    follow.add_argument("--format", choices=("jsonl", "text", "quiet"), default="jsonl")
    follow.add_argument("--once", action="store_true", help="只回补一次后退出")
    follow.set_defaults(func=command_follow)

    events = subparsers.add_parser("events", parents=[common_server], help="读取助手事件日志")
    events.add_argument("--since")
    events.add_argument("--limit", type=int)
    events.add_argument("--talker")
    events.add_argument("--chat-type", choices=("private", "group"))
    events.add_argument("--direction", choices=("incoming", "outgoing", "unknown"))
    events.add_argument("--msg-type")
    events.add_argument("--format", choices=("jsonl", "text"), default="jsonl")
    events.add_argument("--retention-days", type=int, default=DEFAULT_RETENTION_DAYS)
    events.set_defaults(func=command_events)

    clear = subparsers.add_parser("clear", parents=[common_server], help="清除助手本地事件和游标")
    clear.add_argument("--yes", action="store_true")
    clear.set_defaults(func=command_clear)
    return parser


def main():
    parser = build_parser()
    args = parser.parse_args()
    if hasattr(args, "retention_days") and args.retention_days < 1:
        parser.error("--retention-days 必须至少为 1")
    if hasattr(args, "reconcile_seconds") and args.reconcile_seconds < 0:
        parser.error("--reconcile-seconds 不能为负数")
    try:
        args.func(args)
    except KeyboardInterrupt:
        return 130
    except AssistantError as error:
        parser.exit(1, str(error) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
