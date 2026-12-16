# 本地微信实时助手

2026-12-16 13:55:00（上海时间）

`wechat-assistant` 是 `wx-cli` 之上的只读消息层。它不提取密钥、不启动微信影子副本、不发送消息，也不修改微信数据库。密钥、账号解析和微信数据库访问由已安装的 `wx-cli` 负责。

## 1. 工作方式

```text
微信 -> wx-cli server（127.0.0.1:9100）-> SSE message 事件
                                      -> timeline 回补
                                      -> 去重与游标
                                      -> 本地事件日志 / stdout
```

- `snapshot` 通过 `/api/v1/timeline` 读取指定时间窗。
- `follow` 连接 `/api/v1/events`，只处理 `message` 事件。
- 每次连接、重连和收到心跳时，从“最后消息时间”和“最后对账时间”向前回看默认 60 秒，补上 SSE 空窗。
- 稳定事件 ID 由账号、会话、server ID、sort sequence、时间、类型、发送者与正文摘要生成；重放不会重复落盘。
- 服务未运行时会执行 `wx-cli server run --poll-ms 1000`；服务已运行时直接复用。
- 默认只监听回环地址。设置 `--base-url` 和 `--token` 可连接已有服务。

## 2. 命令

```sh
./wechat-assistant status

./wechat-assistant snapshot --since 24h --limit 100 --format text
./wechat-assistant snapshot --since 7d --format jsonl --save

./wechat-assistant follow --format text
./wechat-assistant follow --backfill 1h --format jsonl
./wechat-assistant follow --once --format quiet

./wechat-assistant events --since 24h --format text
./wechat-assistant events --chat-type group --limit 50

./wechat-assistant clear --yes
```

`follow` 首次启动默认从当前时点开始，不批量导入旧聊天。需要历史时使用 `--backfill` 或在首次 `snapshot --save` 时指定 `--since`。

`follow` 的 `--format`：

| 值 | 行为 |
| --- | --- |
| `jsonl` | 每条新消息向 stdout 输出一个 JSON 对象，默认 |
| `text` | 本机终端显示时间、会话、发送者和正文 |
| `quiet` | 只落盘，不输出消息正文 |

`events` 支持 `--since`、`--limit`、`--talker`、`--chat-type`、`--direction` 和 `--msg-type`。

## 3. 本地状态

默认目录：

```text
~/Library/Application Support/wechat-assistant/
```

每个账号独立保存：

- `events.jsonl`：规范化消息事件，可能包含聊天正文；
- `state.json`：最后消息时间、最后对账时间、各会话 sequence 和最后事件 ID。

目录权限为 `0700`，文件为 `0600`。默认保留最近 7 天，可通过 `--retention-days` 调整。

`clear --yes` 只删除助手自己的事件和游标，不删除 `wx-cli` 的密钥、配置、缓存，也不修改微信数据。

## 4. 统一事件

主要字段：

```json
{
  "schema_version": 1,
  "event_id": "sha256",
  "account": "wxid_...",
  "talker": "wxid_...",
  "talker_name": "显示名",
  "chat_type": "private",
  "sender": "wxid_...",
  "sender_name": "显示名",
  "direction": "incoming",
  "server_id": 123,
  "sort_seq": 456,
  "create_time": 1797400000,
  "create_time_iso": "2026-12-16T13:00:00+08:00",
  "msg_type": 1,
  "type": "text",
  "sub_type": 0,
  "text": "正文或可读媒体描述",
  "source": "sse"
}
```

当前类型标签覆盖文本、图片、语音、名片、视频、表情、位置、应用消息、系统和撤回；未知类型保留数字，不静默丢弃。

## 5. 故障与恢复

- SSE 断开后按 1、2、4、8、16、30 秒退避重连。
- 重连成功后先做时间窗回补，再恢复 SSE。
- 每 30 秒心跳也会触发小窗口回补。
- 事件日志写入并 `fsync` 后才原子更新游标。
- 数据库、账号或密钥切换后，应运行 `wx-cli server restart`，再重启助手。

## 6. 已知边界

- 助手依赖 `wx-cli` 已成功读取当前账号。密钥失效或微信未运行时应先修复后端。
- 多个会话、多个分片之间没有统一事务。并发写入期间的 timeline 分页可能变化，60 秒重叠与稳定 ID 用于降低漏记和重复，不能证明事务级完整。
- 手机端与 Mac 微信的同步差异仍属于 `wx-cli` 来源覆盖范围，助手只能处理 Mac 本地已经可见的记录。
- 本地事件日志是明文敏感数据。磁盘备份、同步目录和日志导出需按聊天数据保护。
- 当前交付为命令行助手，不是菜单栏图形界面；不包含发送、自动回复、媒体下载或模型调用。
