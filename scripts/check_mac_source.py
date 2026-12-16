"""Mac 微信阶段 A。只检测文件格式，不查询聊天记录，不将源文件交给 SQLite。"""

import sqlite3
from contextlib import closing
from datetime import datetime
from pathlib import Path

ROOT = Path.home() / "Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files"
MAGIC = b"SQLite format 3\0"


def page_check(page):
    # 仅用单页内存样本验证 SQLite 是否识别文件头。不能据此推断整库一致性。
    with closing(sqlite3.connect(":memory:")) as db:
        try:
            db.deserialize(page)
            db.execute("PRAGMA schema_version").fetchone()
        except sqlite3.DatabaseError as error:
            return error.sqlite_errorname
    return "OK"


def main():
    print(datetime.now().isoformat(timespec="seconds"), "SQLite", sqlite3.sqlite_version)
    with closing(sqlite3.connect(":memory:")) as db:
        db.execute("PRAGMA page_size=4096")
        db.execute("PRAGMA user_version=1")
        control = db.serialize()
    if len(control) != 4096 or not control.startswith(MAGIC) or page_check(control) != "OK":
        raise SystemExit("SQLite positive control failed")
    if page_check(b"X" * 16 + control[16:]) != "SQLITE_NOTADB":
        raise SystemExit("SQLite negative control failed")
    print("Controls OK")
    stores = sorted(p / "db_storage" for p in ROOT.iterdir()
                    if not p.is_symlink() and (p / "db_storage").is_dir())
    if not stores:
        raise SystemExit("No db_storage found")
    for index, store in enumerate(stores, 1):
        if store.is_symlink():
            print(index, "skipped symlink")
            continue
        for folder, pattern in (("message", "message_[0-9]*.db"), ("message", "message_fts.db"),
                                ("session", "session.db"), ("contact", "contact.db")):
            directory = store / folder
            if directory.is_symlink():
                print(index, folder, "skipped symlink")
                continue
            files = sorted(p for p in directory.iterdir() if p.match(pattern)
                           and not p.is_symlink() and p.is_file())
            if not files:
                print(index, pattern, "missing")
            for path in files:
                with path.open("rb", buffering=0) as stream:
                    header = stream.read(16)
                    if header == MAGIC:
                        result = "SQLite header present; contents untested"
                    else:
                        page = header + stream.read(4080)
                        result = page_check(page) if len(page) == 4096 else "short sample"
                print(index, path.name, "WAL", path.with_name(path.name + "-wal").exists(), result)


if __name__ == "__main__":
    try:
        main()
    except OSError as error:
        raise SystemExit(f"File access failed: {type(error).__name__} ({error.errno})") from None
