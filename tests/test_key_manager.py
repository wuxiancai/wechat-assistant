import json
from hashlib import md5
from hashlib import sha256
import os
from pathlib import Path
from secrets import token_hex
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import sqlcipher3

from scripts.key_manager import (WXCLI_KEYCHAIN_SERVICE, KeyRecord, KeyStore, KeyStoreError,
                                 derive_enc_key, import_json, import_tsv, import_wxcli_keychain,
                                 initialize_with_wxkey, key_status, MacOSKeychain, message_salts,
                                 read_salt, verify_enc_key)
from scripts.local_messages import scan
from tests.test_read_bodies import build_sample


class FakeBackend:
    def __init__(self):
        self.values = {}
        self.services = set()

    def _key(self, service, account):
        return service, account

    def load(self, account, service="default", interactive=False):
        self.services.add(service)
        return self.values.get(self._key(service, account))

    def save(self, account, payload, service="default"):
        self.services.add(service)
        self.values[self._key(service, account)] = payload

    def delete(self, account, service="default"):
        self.services.add(service)
        self.values.pop(self._key(service, account), None)


class KeyManager(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory(dir=Path.cwd())
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name) / "wxid_test"
        self.message = self.root / "db_storage/message"
        self.message.mkdir(parents=True)
        self.path = self.message / "message_0.db"
        self.password = "0123456789abcdef0123456789abcdef"
        self.backend = FakeBackend()
        self.store = KeyStore(self.backend)

    def build(self):
        build_sample(self.path, self.password)
        return derive_enc_key(self.path, self.password.encode())

    def test_raw_key_verification_and_scan(self):
        key = self.build()
        salt = read_salt(self.path)[:16].hex()
        table = "Msg_" + md5(b"p").hexdigest()
        with sqlcipher3.connect(self.path) as db:
            db.set_key(self.password)
            db.execute("PRAGMA journal_mode=WAL")
            db.execute("PRAGMA wal_autocheckpoint=0")
            db.execute(f'INSERT INTO "{table}" VALUES (?,?,?,?,?)',
                       (2, 456, 3, 1, "WAL 中的新消息"))
            db.commit()
        self.assertTrue(verify_enc_key(self.path, key))
        self.assertFalse(verify_enc_key(self.path, "00" * 32))
        work = self.root / "work"
        work.mkdir()
        rows, _, _ = scan(self.message, work, recent=22, keyring={salt: key})
        self.assertEqual(len(rows), 22)
        self.assertEqual(sum(row["kind"] == "direct" for row in rows), 2)
        self.assertIn("WAL 中的新消息", {row["body"] for row in rows})

    def test_import_wxcli_json_and_status(self):
        key = self.build()
        salt = read_salt(self.path)[:16].hex()
        config = {"db_root": str(self.root), "wxid": self.root.name,
                  "keys": {salt: key.upper()}}
        record, imported = import_json(self.store, self.root, json.dumps(config).encode())
        self.assertEqual(imported, 1)
        self.assertEqual(record.keys, {salt: key})
        self.assertEqual(key_status(self.store, self.root),
                         {"keychain": "ready", "shards": 1, "covered": 1, "missing": 0})

    def test_import_wxkit_tsv_raw_and_passphrase(self):
        raw = self.build()
        salt = read_salt(self.path)[:16].hex()
        data = f"message/message_0.db\traw\t{raw}\n".encode()
        record, imported = import_tsv(self.store, self.root, data)
        self.assertEqual((imported, record.keys[salt]), (1, raw))
        self.store.delete(self.root)
        passphrase = self.password.encode().hex()
        data = f"message/message_0.db\tpassphrase\t{passphrase}\n".encode()
        record, imported = import_tsv(self.store, self.root, data)
        self.assertEqual((imported, record.keys[salt]), (1, raw))

    def test_import_wxcli_keychain_record(self):
        key = self.build()
        salt = read_salt(self.path)[:16].hex()
        account = sha256((str(self.root) + "\x00" + self.root.name).encode()).hexdigest()
        self.backend.values[(WXCLI_KEYCHAIN_SERVICE, account)] = json.dumps(
            {"db_root": str(self.root), "wxid": self.root.name,
             "keys": {salt: key}}).encode()
        record, imported = import_wxcli_keychain(self.store, self.root, self.backend)
        self.assertEqual((imported, record.keys[salt]), (1, key))

    def test_key_init_scans_original_without_shadow(self):
        home = self.root.parent / "home"
        config = home / ".config/wxcli/config.json"
        config.parent.mkdir(parents=True)
        config.write_text("{}")
        with (patch("scripts.key_manager.sys.stdin.isatty", return_value=True),
              patch("scripts.key_manager.sys.stderr.isatty", return_value=True),
              patch.dict(os.environ, {"HOME": str(home)}),
              patch("scripts.key_manager.find_wxkey", return_value=Path("/fake/wxkey")),
              patch("scripts.key_manager.KeyStore", return_value=object()),
              patch("scripts.key_manager.import_json", return_value=("record", 1)) as imported,
              patch("scripts.key_manager.subprocess.run", return_value=subprocess.CompletedProcess(
                  [], 0)) as run):
            self.assertEqual(initialize_with_wxkey(self.root), ("record", 1))
        self.assertEqual(run.call_args.args[0],
                         ["/fake/wxkey", "setup", "--root", str(self.root)])
        self.assertEqual(run.call_args.kwargs["env"]["WXKEY_NO_ELEVATE"], "1")
        imported.assert_called_once()

    def test_rejects_wrong_or_mismatched_keys_without_saving(self):
        self.build()
        salt = read_salt(self.path)[:16].hex()
        with self.assertRaisesRegex(KeyStoreError, "没有密钥"):
            import_json(self.store, self.root, json.dumps(
                {"db_root": str(self.root), "wxid": self.root.name,
                 "keys": {salt: "00" * 32}}).encode())
        self.assertEqual(self.backend.values, {})
        with self.assertRaisesRegex(KeyStoreError, "db_root"):
            import_json(self.store, self.root, json.dumps(
                {"db_root": str(self.root.parent), "wxid": self.root.name,
                 "keys": {salt: "00" * 32}}).encode())

    def test_record_roundtrip_detects_mismatch(self):
        self.build()
        salt = read_salt(self.path)[:16].hex()
        record = KeyRecord(str(self.root), self.root.name, {salt: "11" * 32})
        self.store.save(record)
        loaded = self.store.load(self.root)
        self.assertEqual(loaded.keys, record.keys)
        self.store.delete(self.root)
        self.assertIsNone(self.store.load(self.root))

    @unittest.skipUnless(sys.platform == "darwin", "macOS Keychain")
    def test_native_keychain_missing_create_update_delete(self):
        backend = MacOSKeychain()
        service = "com.wuxiancai.wechat-local.test." + token_hex(8)
        account = "synthetic-account"
        try:
            self.assertIsNone(backend.load(account, service=service))
            backend.save(account, b'{"synthetic":"first"}', service=service)
            self.assertEqual(backend.load(account, service=service),
                             b'{"synthetic":"first"}')
            backend.save(account, b'{"synthetic":"second"}', service=service)
            self.assertEqual(backend.load(account, service=service),
                             b'{"synthetic":"second"}')
        finally:
            backend.delete(account, service=service)

    def test_cli_key_status_does_not_expose_material(self):
        key = self.build()
        salt = message_salts(self.root)
        self.assertEqual(list(salt), [read_salt(self.path)[:16].hex()])
        result = subprocess.run(["./wechat-local", "--source", str(self.message),
                                 "--key-status"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0)
        status = json.loads(result.stdout)
        self.assertEqual(status["keychain"], "missing")
        self.assertNotIn(key, result.stdout + result.stderr)
        self.assertNotIn(next(iter(salt)), result.stdout + result.stderr)
