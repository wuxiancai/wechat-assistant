from contextlib import closing
from hashlib import md5, sha256
import json
from pathlib import Path
import secrets
import select
import signal
import sqlite3
import subprocess
import sys
import time
from tempfile import TemporaryDirectory
import unittest

import sqlcipher3

from scripts.local_messages import deliver, scan
from tests.test_read_bodies import build_sample


def table(name):
    return "Msg_" + md5(name.encode()).hexdigest()


def create_chat(db, chat):
    db.execute("INSERT INTO Name2Id VALUES(?)", (chat,))
    db.execute(f"""CREATE TABLE {table(chat)}(local_id INTEGER PRIMARY KEY, server_id INTEGER,
                   sort_seq INTEGER, create_time INTEGER, local_type INTEGER, real_sender_id INTEGER,
                   message_content, compress_content)""")


def append(db, chat, number, server=0, text="同文", timestamp=100, sender=1):
    db.execute(f"INSERT INTO {table(chat)} VALUES(?,?,?,?,1,?,?,?)",
               (number, server, number, timestamp, sender, text, "备用文本"))


def setup(path, secret=None):
    db = (sqlcipher3 if secret else sqlite3).connect(path)
    if secret:
        db.set_key(secret)
    db.execute("CREATE TABLE Name2Id(user_name TEXT)")
    db.execute("INSERT INTO Name2Id VALUES ('alice')")
    for peer in ["a@chatroom", "b"]:
        create_chat(db, peer)
    db.commit()
    return db


class LocalMessages(unittest.TestCase):
    def setUp(self):
        root = TemporaryDirectory(dir=Path.cwd())
        self.addCleanup(root.cleanup)
        self.work = Path(root.name)
        self.source = self.work / "本地 消息"
        self.source.mkdir()
        self.path = self.source / "message_0.db"
        self.cursor = self.work / "progress.json"

    def test_native_copy_and_reader(self):
        build_sample(self.path)
        result = subprocess.run(["./wechat-local", "--source", str(self.source), "--recent", "21"],
                                text=True, capture_output=True, check=True)
        self.assertEqual(len(result.stdout.splitlines()), 21)
        self.assertNotIn("同一消息", result.stdout)
        self.assertNotIn("chatroom", result.stdout)

    def test_follow_process_and_restart(self):
        def start():
            proc = subprocess.Popen([sys.executable, "-c",
                "from scripts import local_messages as m; from pathlib import Path; "
                "import sys; m.WORK=Path(sys.argv.pop(1)); m.main()",
                str(self.work), "--follow", "--source", str(self.source)],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0)
            return proc

        def line(stream):
            self.assertTrue(select.select([stream], [], [], 6)[0], "读取超时")
            return stream.readline().decode()

        with closing(setup(self.path)) as db:
            db.execute("PRAGMA journal_mode=WAL")
            proc = start()
            try:
                self.assertIn("基线", line(proc.stderr))
                for i in range(1, 21):
                    append(db, "a@chatroom", i)
                append(db, "b", 1)
                db.commit()
                # 第一行到达后等待批次完成，避免主动中断触发正常的至少一次交付。
                first = line(proc.stdout)
                saved = next(self.work.glob("*.json"))
                end = time.monotonic() + 6
                while not all(json.loads(saved.read_text())["positions"].values()):
                    self.assertLess(time.monotonic(), end)
                    time.sleep(0.01)
            finally:
                proc.send_signal(signal.SIGINT)
                rest, _ = proc.communicate(timeout=5)
            kinds = [json.loads(row)["kind"] for row in (first + rest.decode()).splitlines()]
            self.assertEqual(kinds.count("group"), 20)
            self.assertEqual(kinds.count("direct"), 1)
            append(db, "b", 2, timestamp=222)
            db.commit()
            proc = start()
            try:
                self.assertIn("续读", line(proc.stderr))
            finally:
                proc.send_signal(signal.SIGINT)
                output, _ = proc.communicate(timeout=5)
            self.assertEqual([json.loads(s)["event_time"] for s in output.splitlines()], [222])

    def test_live_wal(self):
        for password in (None, secrets.token_hex(16)):
            with self.subTest(encrypted=bool(password)), TemporaryDirectory(dir=self.work) as folder:
                path = Path(folder) / "message_1.db"
                with closing(setup(path, password)) as db:
                    self.assertEqual(db.execute("PRAGMA journal_mode=WAL").fetchone()[0], "wal")
                    db.execute("PRAGMA wal_autocheckpoint=0")
                    _, progress, _ = scan(path, self.work, password)
                    append(db, "b", 1, text="已提交")
                    db.commit()
                    append(db, "b", 2, text="未提交")
                    def digests():
                        return {p.name: sha256(p.read_bytes()).digest() for p in path.parent.iterdir()}
                    before = digests()
                    rows, _, _ = scan(path, self.work, password, previous=progress)
                    self.assertEqual(digests(), before)
                    self.assertEqual([r["body"] for r in rows], ["已提交"])
                    db.rollback()

    def test_burst_resume_and_new_chat(self):
        rows = []
        with closing(setup(self.path)) as db:
            append(db, "b", 1, text="历史")
            db.commit()
            state, _ = deliver(self.source, self.work, self.cursor, None, "alice", None, rows.append)
            self.assertEqual(rows, [])
            for i in range(1, 21):
                append(db, "a@chatroom", i, text="alice:\n同文")
            append(db, "b", 2, text="好友", sender=2)
            db.commit()
            state, _ = deliver(self.source, self.work, self.cursor, None, "alice", state, rows.append)
            self.assertEqual(len(rows), 21)
            self.assertEqual(sum(r["body"] == "同文" and r["direction"] == "out" for r in rows), 20)
            self.assertEqual(sum(r["direction"] == "in" for r in rows), 1)
            create_chat(db, "c@chatroom")
            append(db, "c@chatroom", 1, text=None)
            db.commit()
        data = self.cursor.read_text()
        for word in ["alice", "同文", "好友", "chatroom"]:
            self.assertNotIn(word, data)
        batch, _, _ = scan(self.source, self.work, previous=json.loads(data))
        self.assertEqual([r["body"] for r in batch], ["备用文本"])

    def test_shards_and_missing_source(self):
        with closing(setup(self.path)) as db:
            append(db, "b", 1, server=101)
            db.commit()
        _, state, _ = scan(self.source, self.work)
        second = self.source / "message_1.db"
        with closing(setup(second)) as db:
            db.execute("UPDATE Name2Id SET user_name='bob' WHERE rowid=1")
            append(db, "b", 1, server=101)
            append(db, "b", 2, server=102)
            append(db, "a@chatroom", 1, server=101)
            db.commit()
        batch, state, _ = scan(self.source, self.work, previous=state)
        self.assertEqual(len(batch), 2)
        self.assertEqual({r["sender"] for r in batch}, {"bob"})
        self.assertEqual(scan(self.source, self.work, previous=state)[0], [])
        self.path.rename(self.work / "moved.db")
        with self.assertRaisesRegex(ValueError, "缺失"):
            scan(self.source, self.work, previous=state)

    def test_recent_orders_by_time(self):
        with closing(setup(self.path)) as db:
            append(db, "b", 1, timestamp=200)
            append(db, "b", 2, timestamp=50)
            db.commit()
        self.assertEqual(scan(self.source, self.work, recent=1)[0][0]["local_id"], 1)
        self.assertEqual(scan(self.source, self.work)[1]["positions"]["message_0.db/" + table("b")][0], 2)

    def test_backdated_batch_and_anchor(self):
        with closing(setup(self.path)) as db:
            _, state, _ = scan(self.source, self.work)
            for i in range(1, 206):
                append(db, "b", i, timestamp=500-i)
            db.commit()
            ids = []
            for expected in [True, True, False]:
                batch, state, more = scan(self.source, self.work, previous=state)
                ids.extend(r["local_id"] for r in batch)
                self.assertEqual(more, expected)
            self.assertEqual(ids, list(range(1, 206)))
            db.execute(f'UPDATE {table("b")} SET server_id=42 WHERE local_id=205')
            db.commit()
        with self.assertRaisesRegex(ValueError, "位置"):
            scan(self.source, self.work, previous=state)

    def test_failed_delivery_and_unreadable_shard(self):
        def failed(item):
            raise BrokenPipeError()
        with closing(setup(self.path)) as db:
            initial, _ = deliver(self.source, self.work, self.cursor, None, None, None, failed)
            saved = self.cursor.read_bytes()
            append(db, "b", 1)
            db.commit()
        with self.assertRaises(BrokenPipeError):
            deliver(self.source, self.work, self.cursor, None, None, initial, failed)
        self.assertEqual(saved, self.cursor.read_bytes())
        self.assertEqual(len(scan(self.source, self.work, previous=initial)[0]), 1)
        (self.source / "message_2.db").write_bytes(b"invalid")
        with self.assertRaisesRegex(ValueError, "文件头"):
            deliver(self.source, self.work, self.cursor, None, None, initial, failed)
        self.assertEqual(saved, self.cursor.read_bytes())
