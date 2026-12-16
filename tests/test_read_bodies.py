from contextlib import closing
from hashlib import md5, sha256
from pathlib import Path
import secrets
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

import sqlcipher3
import zstandard
from scripts.read_bodies import MAX_TEXT, decode_body, read_sample


def build_sample(path, password=None):
    with closing((sqlcipher3 if password else sqlite3).connect(path)) as db:
        if password:
            db.set_key(password)
        db.execute("CREATE TABLE Name2Id(user_name TEXT)")
        db.executemany("INSERT INTO Name2Id VALUES(?)", [("p",), ("g@chatroom",), ("me",)])
        for peer, count, sender in [("p", 1, 3), ("g@chatroom", 20, 1)]:
            table = "Msg_" + md5(peer.encode()).hexdigest()
            db.execute(f"""CREATE TABLE {table}(local_id INTEGER PRIMARY KEY, create_time INTEGER,
                        real_sender_id INTEGER, local_type INTEGER, message_content BLOB)""")
            for i in range(count):
                body = "同一消息💬\n第二行" if i < 2 else f"测试 {i}"
                if sender == 1:
                    body = zstandard.ZstdCompressor(write_content_size=i % 2 == 0).compress(
                        ("p:\r\n" + body).encode())
                db.execute(f"INSERT INTO {table} VALUES (?,123,?,1,?)", (i + 1, sender, body))
        db.commit()


class ReadBodies(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory(dir=Path.cwd())
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "分片 #1.db"

    def check_rows(self, password):
        before = sha256(self.path.read_bytes()).digest()
        rows = list(read_sample(self.path, 21, password))
        group = [r for r in rows if r["group"]]
        private = [r for r in rows if not r["group"]]
        self.assertEqual((len(group), len(private)), (20, 1))
        self.assertEqual(private[0]["sender"], "me")
        self.assertEqual(private[0]["body"], "同一消息💬\n第二行")
        self.assertEqual([r["local_id"] for r in group], list(range(20, 0, -1)))
        for row in group:
            self.assertEqual(row["sender"], "p")
            i = row["local_id"] - 1
            self.assertEqual(row["body"], "同一消息💬\n第二行" if i < 2 else f"测试 {i}")
        self.assertEqual(sha256(self.path.read_bytes()).digest(), before)
        self.assertEqual(list(self.path.parent.iterdir()), [self.path])

    def test_plain(self):
        build_sample(self.path)
        self.check_rows(None)

    def test_encrypted(self):
        secret = secrets.token_hex(20)
        build_sample(self.path, secret)
        self.assertFalse(self.path.read_bytes().startswith(b"SQLite format 3\0"))
        self.check_rows(secret)

    def test_missing_and_wrong_password(self):
        build_sample(self.path, secrets.token_hex(20))
        for key in (None, "wrong"):
            with self.assertRaises(sqlcipher3.DatabaseError):
                list(read_sample(self.path, 1, key))

    def test_bad_or_large_input(self):
        for value, result in [(None, "empty"), (b"\xff", "bad_utf8"),
                              (b"\x28\xb5\x2f\xfdx", "bad_zstd"),
                              (zstandard.ZstdCompressor().compress(b"x" * (MAX_TEXT + 1)), "oversize")]:
            self.assertEqual(decode_body(value, 1, None), (None, result))
        self.assertEqual(decode_body("附件", 3, None), (None, "other_type"))

    def test_xml(self):
        self.assertEqual(decode_body("<msg><appmsg><type>57</type><title>正文</title>"
                                     "<refermsg><content>原文</content></refermsg></appmsg></msg>",
                                     49, None), ("正文", "reply"))
        self.assertEqual(decode_body("<msg>", 49, None), (None, "bad_xml"))
        self.assertEqual(decode_body("p:\n保留", 1, "q"), ("p:\n保留", "text"))

    def test_live_wal_excluded(self):
        build_sample(self.path)
        Path(str(self.path) + "-wal").touch()
        with self.assertRaisesRegex(ValueError, "归档"):
            list(read_sample(self.path, 1))

    def test_missing_sender_and_reply_subtype(self):
        build_sample(self.path)
        table = "Msg_" + md5(b"p").hexdigest()
        with closing(sqlite3.connect(self.path)) as db:
            db.execute(f"UPDATE {table} SET real_sender_id=88,local_type=?,message_content=?",
                       ((57 << 32) | 49, "<appmsg><type>57</type><title>回复</title></appmsg>"))
            db.commit()
        row = next(r for r in read_sample(self.path, 1) if not r["group"])
        self.assertEqual((row["sender"], row["status"], row["body"]), (None, "reply", "回复"))

    def test_only_non_text_is_not_success(self):
        build_sample(self.path)
        with closing(sqlite3.connect(self.path)) as db:
            for name in ("p", "g@chatroom"):
                table = "Msg_" + md5(name.encode()).hexdigest()
                db.execute(f"UPDATE {table} SET local_type=3")
            db.commit()
        result = subprocess.run([sys.executable, "scripts/read_bodies.py", str(self.path)],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout.strip(), '{"group/other_type": 5, "private/other_type": 1}')

    def test_redacted_default_and_limit(self):
        build_sample(self.path)
        command = [sys.executable, "scripts/read_bodies.py", str(self.path), "--limit", "2"]
        result = subprocess.run(command, capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), '{"group/text": 2, "private/text": 1}')
        result = subprocess.run(command + ["--show-text"], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
