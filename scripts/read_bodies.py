"""阶段 A：只读检查经本人授权、已封存的单个微信 4.x 消息库。"""

import argparse
from collections import Counter
from contextlib import closing
from getpass import getpass
from hashlib import md5
import json
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

import sqlcipher3
import zstandard

MAX_TEXT = 4 * 1024 * 1024


def decode_body(value, kind, group_sender):
    if kind not in (1, 49):
        return None, "other_type"
    if not value:
        return None, "empty"
    if isinstance(value, bytes):
        if value.startswith(b"\x28\xb5\x2f\xfd"):
            try:
                if zstandard.frame_content_size(value) > MAX_TEXT:
                    return None, "oversize"
                value = zstandard.ZstdDecompressor(max_window_size=MAX_TEXT).decompress(
                    value, max_output_size=MAX_TEXT, allow_extra_data=False)
            except zstandard.ZstdError:
                return None, "bad_zstd"
        try:
            value = value.decode("utf-8")
        except UnicodeDecodeError:
            return None, "bad_utf8"
    if not isinstance(value, str):
        return None, "bad_format"
    if group_sender:
        for sep in (":\n", ":\r\n"):
            if value.startswith(group_sender + sep):
                value = value[len(group_sender + sep):]
                break
    if kind == 49:
        if "<!DOCTYPE" in value:
            return None, "bad_xml"
        try:
            root = ET.fromstring(value)
        except ET.ParseError:
            return None, "bad_xml"
        app = root if root.tag == "appmsg" else root.find(".//appmsg")
        if app is None or not app.findtext("title"):
            return None, "no_title"
        return app.findtext("title"), "reply" if app.findtext("type") == "57" else "title"
    return (value, "text") if value else (None, "empty")


def read_sample(path, limit, password=None):
    path = path.resolve(strict=True)
    if not path.is_file():
        raise ValueError("请选择单个已封存的消息分片。")
    if any(Path(str(path) + ext).exists() for ext in ("-wal", "-shm", "-journal")):
        raise ValueError("存在日志或共享内存文件，无法确认快照完整。请使用独立一致的归档，保留原文件。")
    with closing(sqlcipher3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True)) as db:
        if password is not None:
            if not password:
                raise ValueError("归档口令不能为空。")
            db.set_key(password)
        db.execute("PRAGMA query_only=ON")
        db.execute("PRAGMA trusted_schema=OFF")
        db.execute("PRAGMA temp_store=MEMORY")
        tables = {name for name, in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if "Name2Id" not in tables:
            raise ValueError("缺少 Name2Id，无法按微信 4.x 格式识别会话。")
        peers = {rowid: name for rowid, name in db.execute("SELECT rowid,user_name FROM Name2Id")
                 if name}
        chats = {"Msg_" + md5(peer.encode()).hexdigest(): peer for peer in peers.values()}
        targets = {name for name in tables if name.startswith("Msg_")}
        if not targets or targets - chats.keys():
            raise ValueError("找不到消息表或部分表无法关联会话，不能确认样本范围。")
        for table in sorted(targets):
            chat = chats[table]
            group = chat.endswith("@chatroom")
            # 表名来自本地计算的固定长度摘要。消息内容始终作为数据处理。
            sql = f'''SELECT local_id, create_time, real_sender_id, local_type,
                             length(CAST(message_content AS BLOB)),
                             CASE WHEN length(CAST(message_content AS BLOB)) <= ?
                                  THEN CAST(message_content AS BLOB) END
                      FROM "{table}" ORDER BY create_time DESC, local_id DESC LIMIT ?'''
            for local_id, timestamp, rowid, raw_type, size, value in db.execute(sql, (MAX_TEXT, limit)):
                sender = peers.get(rowid)
                if size and size > MAX_TEXT:
                    body, status = None, "oversize"
                else:
                    body, status = decode_body(value, raw_type & 0xffffffff, sender if group else None)
                yield dict(chat=chat, group=group, sender=sender, local_id=local_id,
                           timestamp=timestamp, raw_type=raw_type, body=body, status=status)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("snapshot", type=Path)
    parser.add_argument("--encrypted", action="store_true", help="交互输入该归档的 SQLCipher 口令")
    parser.add_argument("--show-text", action="store_true", help="仅在本机终端逐条显示正文")
    parser.add_argument("--limit", type=int, default=5, help="每个会话最近的条数，默认 5")
    args = parser.parse_args()
    if not 1 <= args.limit <= 100:
        parser.error("每个会话抽样 1 至 100 条")
    if args.show_text and not sys.stdout.isatty():
        parser.error("正文只允许显示在交互终端")
    if args.encrypted and not sys.stdin.isatty():
        parser.error("请在本机交互终端输入归档口令")
    password = getpass("归档口令（不是微信登录密码）：") if args.encrypted else None
    counts = Counter()
    try:
        for item in read_sample(args.snapshot, args.limit, password):
            kind = "group" if item["group"] else "private"
            counts[kind + "/" + item["status"]] += 1
            if not item["sender"]:
                counts["unresolved_sender"] += 1
            if args.show_text and item["body"]:
                print(json.dumps([kind, item["timestamp"], item["body"]], ensure_ascii=False))
    except sqlcipher3.DatabaseError:
        parser.exit(2, "无法读取库。请检查归档格式、口令、表结构与文件完整性。\n")
    except OSError:
        parser.exit(2, "无法访问归档文件。\n")
    except ValueError as error:
        parser.exit(2, str(error) + "\n")
    print(json.dumps(counts, sort_keys=True))
    if not any(key.endswith(("/text", "/reply")) for key in counts):
        parser.exit(1, "样本没有可读文本或引用回复。\n")


if __name__ == "__main__":
    main()
