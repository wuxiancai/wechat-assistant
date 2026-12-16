"""微信数据库密钥验证、导入与 macOS Keychain 管理。"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timezone
from hashlib import sha256
import ctypes
import ctypes.util
import hmac
import json
import os
from pathlib import Path
import re
import subprocess
import sys

KEY_SIZE = 32
SALT_SIZE = 16
PAGE_SIZE = 4096
HMAC_SIZE = 64
KDF_ITERATIONS = 256_000
KEYCHAIN_SERVICE = "com.wuxiancai.wechat-local.runtime-keys.v1"
WXCLI_KEYCHAIN_SERVICE = "com.r266.wechat-cli.runtime-keys.v1"
HEX_32 = re.compile(r"[0-9a-fA-F]{64}")
HEX_16 = re.compile(r"[0-9a-fA-F]{32}")


class KeyStoreError(Exception):
    """不包含密钥材料的密钥库错误。"""


class KeychainInteractionRequired(KeyStoreError):
    pass


def account_root(source):
    """从消息目录或分片定位包含 db_storage 的账号目录。"""
    source = Path(source).resolve(strict=True)
    current = source.parent if source.is_file() else source
    for parent in (current, *current.parents):
        if (parent / "db_storage").is_dir() and not (parent / "db_storage").is_symlink():
            return parent
    if current.name == "message" and current.parent.name == "db_storage":
        return current.parent.parent
    return current


def account_ref(root):
    root = Path(root).resolve(strict=True)
    return sha256(str(root).encode()).hexdigest()


def read_salt(path):
    with Path(path).open("rb", buffering=0) as stream:
        header = stream.read(PAGE_SIZE)
    if len(header) < PAGE_SIZE:
        raise KeyStoreError("数据库短于一个 SQLCipher 页面。")
    if header.startswith(b"SQLite format 3\0"):
        raise KeyStoreError("数据库是明文 SQLite，不需要密钥。")
    return header


def verify_enc_key(path, key_hex):
    """按 SQLCipher 4 首页 HMAC 验证 post-KDF raw key。"""
    if not isinstance(key_hex, str) or not HEX_32.fullmatch(key_hex):
        return False
    try:
        page = read_salt(path)
    except (OSError, KeyStoreError):
        return False
    salt = page[:SALT_SIZE]
    mac_salt = bytes(value ^ 0x3A for value in salt)
    mac_key = hashlib_pbkdf2(bytes.fromhex(key_hex), mac_salt, 2, KEY_SIZE)
    digest = hmac.new(mac_key, page[SALT_SIZE:PAGE_SIZE - HMAC_SIZE], "sha512")
    digest.update((1).to_bytes(4, "little"))
    return hmac.compare_digest(digest.digest(), page[PAGE_SIZE - HMAC_SIZE:PAGE_SIZE])


def hashlib_pbkdf2(password, salt, iterations, length):
    from hashlib import pbkdf2_hmac
    return pbkdf2_hmac("sha512", password, salt, iterations, length)


def derive_enc_key(path, password):
    """把 32 字节 passphrase 按 SQLCipher 4 默认参数规范化为 enc_key。"""
    if not isinstance(password, bytes) or len(password) != KEY_SIZE:
        raise KeyStoreError("passphrase 必须是 32 字节。")
    page = read_salt(path)
    key = hashlib_pbkdf2(password, page[:SALT_SIZE], KDF_ITERATIONS, KEY_SIZE).hex()
    if not verify_enc_key(path, key):
        raise KeyStoreError("passphrase 无法通过数据库首页校验。")
    return key


def raw_key_spec(key_hex, salt_hex):
    if not HEX_32.fullmatch(key_hex or "") or not HEX_16.fullmatch(salt_hex or ""):
        raise KeyStoreError("raw key 或 salt 格式无效。")
    return "x'" + key_hex + salt_hex + "'"


@dataclass
class KeyRecord:
    db_root: str
    wxid: str
    keys: dict[str, str] = field(default_factory=dict)
    updated_at: str = ""
    version: int = 1

    def encode(self):
        if not self.db_root or not self.wxid:
            raise KeyStoreError("密钥记录缺少账号信息。")
        clean = {}
        for salt, key in self.keys.items():
            if (not isinstance(salt, str) or not isinstance(key, str)
                    or not HEX_16.fullmatch(salt) or not HEX_32.fullmatch(key)):
                raise KeyStoreError("密钥记录格式无效。")
            clean[salt.lower()] = key.lower()
        value = {
            "version": self.version,
            "db_root": self.db_root,
            "wxid": self.wxid,
            "keys": clean,
            "updated_at": self.updated_at or datetime.now(timezone.utc).isoformat(),
        }
        return json.dumps(value, separators=(",", ":"), sort_keys=True).encode()

    @classmethod
    def decode(cls, payload):
        try:
            value = json.loads(payload)
            record = cls(
                db_root=value["db_root"],
                wxid=value["wxid"],
                keys=value["keys"],
                updated_at=value.get("updated_at", ""),
                version=value.get("version", 1),
            )
        except (KeyError, TypeError, ValueError, json.JSONDecodeError):
            raise KeyStoreError("Keychain 密钥记录格式无效。") from None
        if record.version != 1 or not isinstance(record.keys, dict) or not record.keys:
            raise KeyStoreError("Keychain 密钥记录版本或内容无效。")
        record.encode()
        return record


class MacOSKeychain:
    """直接调用 Security.framework，避免密钥出现在命令行参数中。"""

    def __init__(self):
        if sys.platform != "darwin":
            raise KeyStoreError("Keychain 密钥库仅支持 macOS。")
        security_path = ctypes.util.find_library("Security")
        core_path = ctypes.util.find_library("CoreFoundation")
        if not security_path or not core_path:
            raise KeyStoreError("无法加载 macOS Security.framework。")
        self.security = ctypes.CDLL(security_path)
        self.core = ctypes.CDLL(core_path)
        self.status_ok = 0
        self.item_not_found = -25300
        self.interaction_not_allowed = -25308
        self.user_canceled = -128
        self.auth_failed = -25293
        self._configure()

    def _configure(self):
        c = ctypes
        find = self.security.SecKeychainFindGenericPassword
        find.argtypes = [c.c_void_p, c.c_uint32, c.c_char_p, c.c_uint32, c.c_char_p,
                         c.POINTER(c.c_uint32), c.POINTER(c.c_void_p), c.POINTER(c.c_void_p)]
        find.restype = c.c_int32
        add = self.security.SecKeychainAddGenericPassword
        add.argtypes = [c.c_void_p, c.c_uint32, c.c_char_p, c.c_uint32, c.c_char_p,
                        c.c_uint32, c.c_void_p, c.POINTER(c.c_void_p)]
        add.restype = c.c_int32
        modify = self.security.SecKeychainItemModifyContent
        modify.argtypes = [c.c_void_p, c.c_void_p, c.c_uint32, c.c_void_p]
        modify.restype = c.c_int32
        delete = self.security.SecKeychainItemDelete
        delete.argtypes = [c.c_void_p]
        delete.restype = c.c_int32
        free_content = self.security.SecKeychainItemFreeContent
        free_content.argtypes = [c.c_void_p, c.c_void_p]
        free_content.restype = c.c_int32
        interaction = self.security.SecKeychainSetUserInteractionAllowed
        interaction.argtypes = [c.c_ubyte]
        interaction.restype = c.c_int32
        self.core.CFRelease.argtypes = [c.c_void_p]
        self.core.CFRelease.restype = None

    def _find(self, service, account, include_item=False):
        data = ctypes.c_void_p()
        size = ctypes.c_uint32()
        item = ctypes.c_void_p()
        status = self.security.SecKeychainFindGenericPassword(
            None, len(service), service.encode(), len(account), account.encode(),
            ctypes.byref(size), ctypes.byref(data), ctypes.byref(item) if include_item else None,
        )
        return status, data, size.value, item

    def _error(self, status, action):
        if status == self.status_ok:
            return None
        if status == self.item_not_found:
            return None
        if status == self.interaction_not_allowed:
            return KeychainInteractionRequired("Keychain 需要当前程序授权后才能读取。")
        if status in (self.user_canceled, self.auth_failed):
            return KeyStoreError("Keychain 授权被取消或拒绝。")
        return KeyStoreError(f"{action}失败（OSStatus {status}）。")

    def load(self, account, service=KEYCHAIN_SERVICE, interactive=False):
        allowed = ctypes.c_ubyte(1 if interactive else 0)
        self.security.SecKeychainSetUserInteractionAllowed(allowed)
        status, data, size, _ = self._find(service, account)
        try:
            if status == self.item_not_found:
                return None
            error = self._error(status, "读取 Keychain")
            if error:
                raise error
            try:
                return ctypes.string_at(data, size)
            finally:
                self.security.SecKeychainItemFreeContent(None, data)
        finally:
            self.security.SecKeychainSetUserInteractionAllowed(ctypes.c_ubyte(1))

    def save(self, account, payload, service=KEYCHAIN_SERVICE):
        self.security.SecKeychainSetUserInteractionAllowed(ctypes.c_ubyte(0))
        status, _, _, item = self._find(service, account, include_item=True)
        value = ctypes.create_string_buffer(payload)
        try:
            if status == self.status_ok:
                try:
                    status = self.security.SecKeychainItemModifyContent(
                        item, None, len(payload), ctypes.cast(value, ctypes.c_void_p))
                finally:
                    self.core.CFRelease(item)
            elif status == self.item_not_found:
                status = self.security.SecKeychainAddGenericPassword(
                    None, len(service), service.encode(), len(account), account.encode(),
                    len(payload), ctypes.cast(value, ctypes.c_void_p), None,
                )
            error = self._error(status, "写入 Keychain")
            if error:
                raise error
        finally:
            self.security.SecKeychainSetUserInteractionAllowed(ctypes.c_ubyte(1))

    def delete(self, account, service=KEYCHAIN_SERVICE):
        self.security.SecKeychainSetUserInteractionAllowed(ctypes.c_ubyte(0))
        status, _, _, item = self._find(service, account, include_item=True)
        try:
            if status == self.item_not_found:
                return
            if status != self.status_ok:
                raise self._error(status, "查询 Keychain")
            try:
                status = self.security.SecKeychainItemDelete(item)
            finally:
                self.core.CFRelease(item)
            error = self._error(status, "删除 Keychain 记录")
            if error:
                raise error
        finally:
            self.security.SecKeychainSetUserInteractionAllowed(ctypes.c_ubyte(1))


class KeyStore:
    def __init__(self, backend=None):
        self.backend = backend or MacOSKeychain()

    def load(self, root, interactive=False):
        root = Path(root).resolve(strict=True)
        payload = self.backend.load(account_ref(root), interactive=interactive)
        if payload is None:
            return None
        record = KeyRecord.decode(payload)
        if Path(record.db_root).resolve() != root:
            raise KeyStoreError("Keychain 记录与当前账号目录不匹配。")
        return record

    def save(self, record):
        payload = record.encode()
        root = Path(record.db_root).resolve(strict=True)
        account = account_ref(root)
        self.backend.save(account, payload)
        readback = self.backend.load(account, interactive=False)
        if readback != payload:
            raise KeyStoreError("Keychain 写入后回读不一致。")
        return record

    def delete(self, root):
        root = Path(root).resolve(strict=True)
        self.backend.delete(account_ref(root))


def message_salts(root):
    folder = Path(root) / "db_storage" / "message"
    result = {}
    if not folder.is_dir() or folder.is_symlink():
        return result
    for path in sorted(folder.iterdir()):
        if path.is_symlink() or not path.is_file():
            continue
        if not re.fullmatch(r"message_[0-9]+\.db", path.name):
            continue
        try:
            salt = read_salt(path)[:SALT_SIZE].hex()
        except (OSError, KeyStoreError):
            continue
        result.setdefault(salt, []).append(path)
    return result


def database_salts(root):
    storage = Path(root) / "db_storage"
    result = {}
    if not storage.is_dir() or storage.is_symlink():
        return result
    for folder, dirs, files in os.walk(storage, followlinks=False):
        dirs[:] = [name for name in dirs if not Path(folder, name).is_symlink()]
        for name in files:
            path = Path(folder) / name
            if path.suffix != ".db" or path.is_symlink() or not path.is_file():
                continue
            try:
                if path.stat().st_size < PAGE_SIZE:
                    continue
                salt = read_salt(path)[:SALT_SIZE].hex()
            except (OSError, KeyStoreError):
                continue
            result.setdefault(salt, []).append(path)
    return result


def _merge_verified(store, root, wxid, candidates):
    available = database_salts(root)
    verified = {}
    for salt, key in candidates.items():
        if not isinstance(salt, str) or not isinstance(key, str):
            continue
        salt, key = salt.lower(), key.lower()
        if not HEX_16.fullmatch(salt) or not HEX_32.fullmatch(key):
            continue
        if not any(verify_enc_key(path, key) for path in available.get(salt, [])):
            continue
        verified[salt] = key
    if not verified:
        raise KeyStoreError("没有密钥通过当前微信数据库首页校验。")
    current = store.load(root)
    merged = dict(current.keys) if current else {}
    merged.update(verified)
    record = KeyRecord(db_root=str(Path(root).resolve()), wxid=wxid or Path(root).name,
                       keys=merged)
    store.save(record)
    return record, len(verified)


def import_json(store, root, data):
    try:
        config = json.loads(data)
        configured_root = Path(config["db_root"]).resolve(strict=True)
        keys = config["keys"]
        wxid = config["wxid"]
    except (KeyError, TypeError, ValueError, OSError, json.JSONDecodeError):
        raise KeyStoreError("wx-cli 配置格式无效。") from None
    root = Path(root).resolve(strict=True)
    if configured_root != root:
        raise KeyStoreError("配置中的 db_root 与当前账号目录不一致。")
    if not isinstance(keys, dict) or not isinstance(wxid, str) or not wxid:
        raise KeyStoreError("wx-cli 配置缺少有效密钥或账号。")
    return _merge_verified(store, root, wxid, keys)


def _database_from_relative(root, relative):
    storage = Path(root).resolve() / "db_storage"
    clean = relative.replace("\\", "/").lstrip("/")
    if clean.startswith("db_storage/"):
        clean = clean[len("db_storage/"):]
    raw = storage / clean
    if raw.is_symlink():
        raise KeyStoreError("TSV 指向符号链接。")
    target = raw.resolve(strict=True)
    try:
        target.relative_to(storage)
    except ValueError:
        raise KeyStoreError("TSV 路径越过当前账号目录。") from None
    if target.is_symlink() or not target.is_file():
        raise KeyStoreError("TSV 指向的数据库不是普通文件。")
    return target


def import_tsv(store, root, data):
    candidates = {}
    try:
        lines = data.decode("utf-8").splitlines()
    except UnicodeDecodeError:
        raise KeyStoreError("TSV 不是 UTF-8 文本。") from None
    for number, line in enumerate(lines, 1):
        if not line.strip():
            continue
        parts = line.split("\t")
        if len(parts) != 3:
            raise KeyStoreError(f"TSV 第 {number} 行格式无效。")
        relative, mode, key_hex = parts
        if not HEX_32.fullmatch(key_hex):
            raise KeyStoreError(f"TSV 第 {number} 行密钥格式无效。")
        try:
            path = _database_from_relative(root, relative)
            if mode == "passphrase":
                key_hex = derive_enc_key(path, bytes.fromhex(key_hex))
            elif mode != "raw":
                raise KeyStoreError(f"TSV 第 {number} 行模式无效。")
            salt = read_salt(path)[:SALT_SIZE].hex()
        except OSError:
            raise KeyStoreError(f"TSV 第 {number} 行数据库不可访问。") from None
        if verify_enc_key(path, key_hex):
            candidates[salt] = key_hex
    if not candidates:
        raise KeyStoreError("TSV 中没有通过校验的密钥。")
    return _merge_verified(store, root, Path(root).name, candidates)


def import_wxcli_keychain(store, root, backend=None):
    root = Path(root).resolve(strict=True)
    wxid = root.name
    account = sha256((str(root) + "\x00" + wxid).encode()).hexdigest()
    backend = backend or MacOSKeychain()
    payload = backend.load(account, service=WXCLI_KEYCHAIN_SERVICE, interactive=True)
    if payload is None:
        raise KeyStoreError("未找到当前账号的 wx-cli Keychain 记录。")
    try:
        record = json.loads(payload)
        keys = record["keys"]
        if Path(record["db_root"]).resolve() != root or record["wxid"] != wxid:
            raise KeyError
    except (KeyError, TypeError, ValueError, OSError, json.JSONDecodeError):
        raise KeyStoreError("wx-cli Keychain 记录与当前账号不匹配。") from None
    return _merge_verified(store, root, wxid, keys)


def key_status(store, root):
    salts = message_salts(root)
    total = sum(len(paths) for paths in salts.values())
    try:
        record = store.load(root)
    except KeychainInteractionRequired:
        return {"keychain": "interaction_required", "shards": total, "covered": 0,
                "missing": total}
    covered = sum(len(paths) for salt, paths in salts.items()
                  if record and salt in record.keys
                  and any(verify_enc_key(path, record.keys[salt]) for path in paths))
    return {"keychain": "ready" if record else "missing", "shards": total,
            "covered": covered, "missing": total - covered}


def find_wxkey():
    candidates = [os.environ.get("WX_KEY_BIN"),
                  Path(__file__).resolve().parents[1] / ".local-reader/bin/wxkey"]
    for candidate in candidates:
        if candidate and Path(candidate).is_file() and os.access(candidate, os.X_OK):
            return Path(candidate)
    for folder in os.environ.get("PATH", "").split(os.pathsep):
        candidate = Path(folder) / "wxkey"
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return candidate
    raise KeyStoreError("未找到 wxkey。先运行 scripts/build_wxkey.sh，或设置 WX_KEY_BIN。")


def initialize_with_wxkey(root):
    if not sys.stdin.isatty() or not sys.stderr.isatty():
        raise KeyStoreError("wxkey 初始化需要本机交互终端。")
    root = Path(root).resolve(strict=True)
    binary = find_wxkey()
    env = os.environ.copy()
    env["WXKEY_NO_ELEVATE"] = "1"
    env.setdefault("WXKEY_SETUP_TIMEOUT", "90s")
    result = subprocess.run([str(binary), "setup", "--root", str(root)], env=env, check=False)
    if result.returncode:
        raise KeyStoreError("原版微信进程取钥未完成。未启动影子微信，也未修改微信客户端。")
    config = Path.home() / ".config/wxcli/config.json"
    try:
        data = config.read_bytes()
    except OSError:
        raise KeyStoreError("wxkey 未生成可导入的配置。") from None
    return import_json(KeyStore(), root, data)
