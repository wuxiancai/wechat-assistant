"""读取本地消息。无网络、无微信客户端调用。"""

import argparse
from contextlib import ExitStack
import fcntl
from getpass import getpass
from hashlib import sha256
import heapq
import json
import os
from pathlib import Path
import subprocess
import sys
import time

import sqlcipher3

from scripts.local_source import (ChangedDuringCopy, conversations, event, open_shard,
                                  plain_header, records, shards, signature)

WORK = Path(__file__).resolve().parents[1] / ".local-reader"
ROOT = Path.home() / "Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files"
RECENT = 256


def scan(source, work, password=None, account=None, *, previous=None, recent=0, limit=100):
    """移植 wxkit 的 baseline / changes，按表内编号续读，跨表合并表头。"""
    baseline = not recent and previous is None
    paths = shards(source)
    old = previous["positions"] if previous else {}
    positions = dict(old)
    seen = {k: list(v) for k, v in previous["seen"].items()} if previous else {}
    found = set()
    heads = []
    streams = []
    batch = []
    with ExitStack() as stack:
        for path in paths:
            db = stack.enter_context(open_shard(path, password, work))
            found.add((path.name, None))
            for table, chat, peers in conversations(db):
                key = path.name + "/" + table
                found.add((path.name, table))
                positions.setdefault(key, None)
                rows = records(db, table, old.get(key), RECENT if baseline else recent, baseline)
                if baseline:
                    ids = seen.setdefault(table, [])
                    for pos, _ in rows:
                        if positions[key] is None:
                            positions[key] = list(pos)
                        if pos[1] and pos[1] not in ids and len(ids) < RECENT:
                            ids.insert(0, pos[1])
                    continue
                streams.append((db, key, table, chat, peers, rows))
        if previous and (any((p, None) not in found for p in previous["shards"])
                         or any(tuple(k.split("/", 1)) not in found for k in old)):
            raise ValueError("分片或会话表缺失，保留原进度。")
        if not positions:
            raise ValueError("没有找到微信消息表。")

        def push(index):
            row = next(streams[index][-1], None)
            if row:
                pos, query = row
                order = (pos[3], pos[2], pos[0])
                if recent:
                    order = tuple(-x for x in order)
                heapq.heappush(heads, (order, index, pos, query))

        for index in range(len(streams)):
            push(index)
        while heads and len(batch) < (recent or limit):
            _, index, pos, query = heapq.heappop(heads)
            db, key, table, chat, peers, _ = streams[index]
            positions[key] = list(pos)
            ids = seen.setdefault(table, [])
            if not pos[1] or pos[1] not in ids:
                item = event(db, query, pos, chat, peers, account)
                item["shard"] = key.split("/", 1)[0]
                item["conversation"] = table
                batch.append(item)
                if pos[1]:
                    ids.append(pos[1])
                    del ids[:-RECENT]
            push(index)
        if paths != shards(source):
            raise ChangedDuringCopy
    if recent:
        batch.reverse()
    return batch, {"positions": positions, "seen": seen, "shards": [p.name for p in paths]}, bool(heads)


def checkpoint(path, state):
    temp = path.with_suffix(".tmp")
    with temp.open("w", encoding="utf-8") as out:
        json.dump(state, out, separators=(",", ":"))
        out.flush()
        os.fsync(out.fileno())
    os.replace(temp, path)


def deliver(source, work, path, password, account, state, output):
    batch, updated, more = scan(source, work, password, account, previous=state)
    for item in batch:
        output(item)
    if updated != state:
        checkpoint(path, updated)
    return updated, more


def follow(source, work, password, account, output, reset, interval):
    identity = sha256(json.dumps([str(source), account]).encode()).hexdigest()
    cursor = work / (identity + ".json")
    with cursor.with_suffix(".lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("该来源已有监听任务。") from None
        state = None
        if not reset and cursor.exists():
            state = json.loads(cursor.read_text())
            if not isinstance(state, dict) or not all(
                isinstance(state.get(key), kind) for key, kind in
                (("positions", dict), ("seen", dict), ("shards", list))
            ):
                raise ValueError("本地进度格式无效，已停止续读。")
        last = None
        while True:
            try:
                current = {p: signature(p) for p in shards(source)}
                if current != last:
                    initial = state is None
                    state, more = deliver(source, work, cursor, password, account, state, output)
                    if last is None:
                        print("已建立当前基线，等候新消息。" if initial else "已从保存位置续读。",
                              file=sys.stderr, flush=True)
                    last = current
                    while more:
                        state, more = deliver(source, work, cursor, password, account, state, output)
            except ChangedDuringCopy:
                last = None
                print("源文件正在变动，稍后重试。", file=sys.stderr, flush=True)
            time.sleep(interval)


def stores():
    return sorted(p / "db_storage/message" for p in ROOT.iterdir()
                  if not p.is_symlink() and (p / "db_storage/message").is_dir())


def read_image(image, show_text):
    if sys.platform != "darwin":
        raise ValueError("本地图片识别需要 macOS。")
    program = Path(__file__).with_name("recognize_image.swift")
    proc = subprocess.run(["/usr/bin/swift", str(program), str(image.resolve())],
                          stdout=subprocess.PIPE)
    if proc.returncode:
        sys.exit(proc.returncode)
    regions = json.loads(proc.stdout)
    print(json.dumps({"source": "local_image", "regions": len(regions),
                      "characters": sum(map(len, regions))}))
    if show_text:
        for i, body in enumerate(regions, 1):
            print(json.dumps({"region": i, "text": body}, ensure_ascii=False))


def main():
    parser = argparse.ArgumentParser(prog="wechat-local", description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--image", type=Path, help="离线识别指定的本地聊天图片，仅统计文字区域")
    source.add_argument("--list", action="store_true", help="仅列出本机库编号、分片数与文件头状态")
    source.add_argument("--store", type=int, help="按本次列表编号选择一套本机库")
    source.add_argument("--source", type=Path, help="一个授权的消息分片文件或其所在目录")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--follow", action="store_true", help="首次从现在开始，后续自动补读")
    mode.add_argument("--recent", type=int, help="读取最近 N 条，不改变续读位置，默认 20")
    parser.add_argument("--reset", action="store_true", help="与 --follow 使用，放弃旧进度，从现在开始")
    parser.add_argument("--encrypted", action="store_true", help="交互输入数据库口令")
    parser.add_argument("--show-text", action="store_true", help="本机交互终端显示会话、发送者及正文")
    parser.add_argument("--self-id", help="当前账号 ID，用于判断收发方向")
    args = parser.parse_args()
    if args.show_text and not sys.stdout.isatty():
        parser.error("正文只能显示在本机交互终端")
    if args.image is not None:
        if args.recent is not None or args.follow or args.reset or args.encrypted or args.self_id:
            parser.error("图片来源仅支持 --show-text，不支持数据库选项")
        return read_image(args.image, args.show_text)
    if args.list:
        choices = stores()
        for index, directory in enumerate(choices, 1):
            files = shards(directory)
            count = sum(plain_header(p) for p in files)
            print(f"本机库 {index}　消息分片 {len(files)}　标准 SQLite 文件头 {count}")
        if not choices:
            parser.exit(1, "未发现默认位置的本机库。\n")
        return
    if args.reset and not args.follow:
        parser.error("--reset 仅用于重新开始监听")
    if args.recent is not None and not 1 <= args.recent <= 200:
        parser.error("--recent 范围为 1 至 200")
    if args.store is not None:
        choices = stores()
        if not 1 <= args.store <= len(choices):
            parser.error("本机库编号不存在")
        path = choices[args.store - 1]
    else:
        path = args.source
    path = path.resolve(strict=True)
    password = None
    if args.encrypted:
        if not sys.stdin.isatty():
            parser.error("请在交互终端输入数据库口令")
        password = getpass("已授权的数据库口令（非微信登录密码）：")
        if not password:
            parser.error("口令不能为空")

    def output(item):
        if not args.show_text:
            item = {k: item[k] for k in ("event_time", "kind", "direction", "raw_type", "status")}
        print(json.dumps(item, ensure_ascii=False), flush=True)

    WORK.mkdir(mode=0o700, exist_ok=True)
    if args.follow:
        follow(path, WORK, password, args.self_id, output, args.reset, 1)
    else:
        batch, _, _ = scan(path, WORK, password, args.self_id, recent=args.recent or 20)
        for item in batch:
            output(item)
        print(f"读取 {len(batch)} 条。", file=sys.stderr)


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main()
    except KeyboardInterrupt:
        pass
    except ChangedDuringCopy:
        sys.exit("复制时来源发生变化，请重试。")
    except (OSError, subprocess.CalledProcessError):
        sys.exit("本机源文件或工作目录访问失败，请核对路径及权限。")
    except sqlcipher3.DatabaseError:
        sys.exit("消息库无法读取，请检查格式、口令和分片完整性。")
    except ValueError as error:
        sys.exit(str(error))
