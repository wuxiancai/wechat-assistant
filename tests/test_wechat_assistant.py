import io
import json
from pathlib import Path
import stat
from types import SimpleNamespace
from tempfile import TemporaryDirectory
import time
import unittest
from unittest.mock import patch

from scripts.wechat_assistant import (
    Backend,
    Committer,
    EventStore,
    catch_up,
    normalize_message,
    parse_sse_stream,
    parse_time,
    resolve_account,
)


def raw_message(number=1, text="消息"):
    return {
        "sort_seq": 100 + number,
        "server_id": 200 + number,
        "msg_type": 1,
        "sub_type": 0,
        "sender": "wxid_friend",
        "talker": "wxid_friend",
        "talker_display_name": "好友",
        "create_time": 1_800_000_000 + number,
        "status": 0,
        "sender_display_name": "好友",
        "direction": "incoming",
        "snippet": text,
    }


class Assistant(unittest.TestCase):
    def test_normalize_and_stable_dedup_id(self):
        first = normalize_message(raw_message(), "wxid_me", "timeline")
        second = normalize_message(raw_message(), "wxid_me", "sse")
        self.assertEqual(first["event_id"], second["event_id"])
        self.assertEqual(first["chat_type"], "private")
        self.assertEqual(first["type"], "text")
        self.assertEqual(first["text"], "消息")
        changed = normalize_message(raw_message(text="另一条"), "wxid_me", "timeline")
        self.assertNotEqual(first["event_id"], changed["event_id"])

    def test_parse_time_forms(self):
        self.assertEqual(parse_time("123"), 123)
        self.assertLess(parse_time("1h"), int(time.time()))
        self.assertLess(abs(parse_time("now") - time.time()), 2)
        self.assertGreater(parse_time("yesterday"), 0)

    def test_resolve_account_from_cli_status(self):
        output = """WeChat: running
Accounts:
  wxid_old  key ✗ no cache
  wxid_me (我)  key ✅ no cache
"""
        with (patch("scripts.wechat_assistant.server_status",
                    return_value={"current_account": None}),
              patch("scripts.wechat_assistant.run_cli",
                    return_value=SimpleNamespace(returncode=0, stdout=output, stderr=""))):
            self.assertEqual(resolve_account(SimpleNamespace(account=None)), "wxid_me")

    def test_sse_parser(self):
        stream = io.BytesIO(
            b"event: message\n"
            b'data: {"type":"message","messages":[]}\n\n'
            b": keepalive\n\n"
            b"event: heartbeat\n"
            b'data: {"type":"heartbeat"}\n\n'
        )
        events = list(parse_sse_stream(stream))
        self.assertEqual([name for name, _ in events], ["message", "heartbeat"])
        self.assertEqual(events[1][1]["type"], "heartbeat")

    def test_store_commit_dedup_and_private_permissions(self):
        with TemporaryDirectory(dir=Path.cwd()) as folder:
            with patch.dict("os.environ", {"WECHAT_ASSISTANT_STATE": folder}):
                store = EventStore("wxid_me")
                committer = Committer(store, "quiet")
                event = normalize_message(raw_message(), "wxid_me", "timeline")
                self.assertEqual(len(committer.commit([event, event])), 1)
                self.assertEqual(len(committer.commit([event])), 0)
                state = store.load_state()
                self.assertEqual(state["account"], "wxid_me")
                self.assertEqual(store.load_events(), [event])
                self.assertEqual(stat.S_IMODE(store.root.stat().st_mode), 0o700)
                self.assertEqual(stat.S_IMODE(store.events_path.stat().st_mode), 0o600)

    def test_prune_removes_old_events(self):
        with TemporaryDirectory(dir=Path.cwd()) as folder:
            with patch.dict("os.environ", {"WECHAT_ASSISTANT_STATE": folder}):
                store = EventStore("wxid_me", retention_days=1)
                old = normalize_message(
                    {**raw_message(), "create_time": int(time.time()) - 3 * 86400},
                    "wxid_me",
                    "timeline",
                )
                current = normalize_message(raw_message(), "wxid_me", "timeline")
                store.append([old, current])
                self.assertEqual(store.prune(), 1)
                self.assertEqual([item["event_id"] for item in store.load_events()],
                                 [current["event_id"]])

    def test_catch_up_pages_and_deduplicates(self):
        backend = Backend("http://127.0.0.1:9100", "wxid_me", "我", True)
        pages = [
            {
                "items": [raw_message(1)],
                "paging": {"has_more": True},
            },
            {
                "items": [raw_message(1), raw_message(2)],
                "paging": {"has_more": False},
            },
        ]
        with TemporaryDirectory(dir=Path.cwd()) as folder:
            with patch.dict("os.environ", {"WECHAT_ASSISTANT_STATE": folder}):
                store = EventStore("wxid_me")
                committer = Committer(store, "quiet")
                with patch("scripts.wechat_assistant.fetch_timeline_page",
                           side_effect=pages) as fetch:
                    count = catch_up(backend, committer, since=100)
                self.assertEqual(count, 2)
                self.assertEqual(fetch.call_count, 2)
                offsets = [call.kwargs["offset"] for call in fetch.call_args_list]
                self.assertEqual(offsets, [0, 1])
                self.assertGreater(store.load_state()["last_reconciled_time"], 0)
