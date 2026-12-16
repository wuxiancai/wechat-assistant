"""微信本地库只读适配。上游版本与许可见 third_party/README.md。"""

from contextlib import closing, contextmanager
from hashlib import md5
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

import sqlcipher3

from scripts.key_manager import SALT_SIZE, raw_key_spec, read_salt
from scripts.read_bodies import MAX_TEXT, decode_body

# wxkit/src/domain/message.rs visit_shards
TABLES = "SELECT name FROM main.sqlite_schema WHERE type='table' AND name GLOB 'Msg_*'"
SENDERS = "SELECT rowid, user_name FROM Name2Id WHERE user_name IS NOT NULL"
# wx-cli/cmd/wechat-cli/message_cursor.go findMessageTokenAnchor
ANCHOR = "local_id = ? AND COALESCE(server_id, 0) = ? AND sort_seq = ? AND create_time = ?"


class ChangedDuringCopy(Exception):
    """变更期间重试，不能推进进度。"""


def shards(source):
    if source.is_file():
        return [source]
    paths = sorted(p for p in source.iterdir()
                   if re.fullmatch(r"message_[0-9]+\.db", p.name) and not p.is_symlink() and p.is_file())
    if not paths:
        raise ValueError("未发现 message_数字.db 消息分片。")
    return paths


def signature(path):
    parts = []
    for ext in ("", "-wal", "-journal"):
        part = Path(str(path) + ext)
        if part.is_symlink():
            raise ValueError("不读取指向其他路径的数据库及日志链接。")
        try:
            st = part.stat()
        except FileNotFoundError:
            if not ext:
                raise
            parts.append(None)
        else:
            parts.append((st.st_ino, st.st_mtime_ns, st.st_size))
    return tuple(parts)


def plain_header(path):
    with path.open("rb", buffering=0) as stream:
        return stream.read(16) == b"SQLite format 3\0"


def clone(source, target):
    if sys.platform == "darwin":
        # APFS 优先写时复制，避免每次轮询完整复制大分片。
        subprocess.run(["/bin/cp", "-c", str(source), str(target)], check=True,
                       stderr=subprocess.DEVNULL)
    else:
        shutil.copyfile(source, target)


@contextmanager
def open_shard(path, password, work, keyring=None):
    plain = plain_header(path)
    if password is None and not plain and not keyring:
        raise ValueError("消息库没有明文 SQLite 文件头。需要匹配的授权 SQLCipher 密钥或可读归档。")
    salt_hex = read_salt(path)[:SALT_SIZE].hex() if not plain else None
    key = None
    if password is not None:
        key = password
    elif salt_hex:
        enc_key = keyring.get(salt_hex) if keyring else None
        if not enc_key:
            raise ValueError("当前消息分片没有匹配的 Keychain 密钥，请刷新或重新导入。")
        key = raw_key_spec(enc_key, salt_hex)
    stamp = signature(path)
    if stamp[2] and stamp[2][-1]:
        raise ValueError("发现非空回滚日志，无法确认一致性。请在来源稳定后重试。")
    with TemporaryDirectory(dir=work) as folder:
        copy = Path(folder) / "snapshot.db"
        try:
            clone(path, copy)
            if stamp[1]:
                clone(Path(str(path) + "-wal"), Path(str(copy) + "-wal"))
        except (OSError, subprocess.CalledProcessError):
            if signature(path) != stamp:
                raise ChangedDuringCopy from None
            raise
        if signature(path) != stamp:
            raise ChangedDuringCopy
        # 仅在私有副本中重建共享内存。让 SQLite 读取 WAL 的已提交事务。
        with closing(sqlcipher3.connect(copy.as_uri() + "?mode=ro", uri=True)) as db:
            if key is not None:
                db.set_key(key)
            db.execute("PRAGMA query_only=ON")
            db.execute("PRAGMA trusted_schema=OFF")
            db.execute("PRAGMA temp_store=MEMORY")
            db.execute("BEGIN")
            db.execute("SELECT count(*) FROM sqlite_master").fetchone()
            yield db


def conversations(db):
    tables = {row[0] for row in db.execute(TABLES)}
    peers = {i: name for i, name in db.execute(SENDERS) if name}
    names = {"Msg_" + md5(name.encode()).hexdigest(): name for name in peers.values()}
    for table in sorted(tables):
        if not re.fullmatch("Msg_[0-9a-fA-F]{32}", table):
            continue
        # 没有映射时仍然输出该表的事件，显式标记未知会话。
        yield table, names.get(table), peers


def records(db, table, anchor, recent, baseline):
    columns = {row[1] for row in db.execute(f'PRAGMA table_info("{table}")')}
    server = "coalesce(server_id,0)" if "server_id" in columns else "0"
    seq = "coalesce(sort_seq,0)" if "sort_seq" in columns else "0"
    fields = f"local_id, {server}, {seq} AS msg_order, create_time"
    if anchor:
        condition = ANCHOR.replace("COALESCE(server_id, 0)", server).replace("sort_seq", seq)
        if not db.execute(f'SELECT 1 FROM "{table}" WHERE {condition}', anchor).fetchone():
            raise ValueError("上次消息位置已变化，已暂停续读。请核对来源后重新建立基线。")
    # local_id 是表内的推进顺序，时间回退也不能跳过新行。
    query = f'SELECT {fields} FROM "{table}"'
    if recent:
        order = "local_id DESC" if baseline else "create_time DESC, msg_order DESC, local_id DESC"
        query += f" ORDER BY {order} LIMIT ?"
        args = (recent,)
    else:
        query += " WHERE local_id > ? ORDER BY local_id"
        args = (anchor[0] if anchor else -1,)
    fallback = "compress_content" if "compress_content" in columns else "NULL"
    raw = f"coalesce(nullif(nullif(message_content, ''), x''), {fallback})"
    body_query = f'''SELECT real_sender_id, local_type, length(CAST({raw} AS BLOB)),
                       CASE WHEN length(CAST({raw} AS BLOB)) <= ?
                            THEN CAST({raw} AS BLOB) END FROM "{table}" WHERE local_id=?'''
    for position in db.execute(query, args):
        yield position, body_query


def event(db, query, position, chat, peers, account):
    local_id, server_id, seq, timestamp = position
    rowid, raw_type, size, raw = db.execute(query, (MAX_TEXT, local_id)).fetchone()
    sender = peers.get(rowid)
    group = chat is not None and chat.endswith("@chatroom")
    if size and size > MAX_TEXT:
        body, status = None, "oversize"
    else:
        body, status = decode_body(raw, raw_type & 0xffffffff, sender if group else None)
    direction = "unknown" if not sender or not account else ("out" if sender == account else "in")
    return dict(type="message", event_time=timestamp, chat=chat, sender=sender,
                kind=("group" if group else "direct") if chat else "unknown", direction=direction,
                local_id=local_id, server_id=server_id, sort_seq=seq, raw_type=raw_type,
                status=status, body=body)
