# Backend API Contract

GUI 默认连接：

```text
http://127.0.0.1:9100
```

## Health

```http
GET /api/v1/health
```

```json
{
  "ready": true,
  "current_account": {
    "wxid": "account-id",
    "name": "当前账号"
  },
  "capabilities": ["search_filters", "timeline_filters"]
}
```

## Timeline

```http
GET /api/v1/timeline
```

参数：

| 参数 | 说明 |
| --- | --- |
| `since` / `until` | Unix 秒、相对时间或本机时间 |
| `limit` / `offset` | 分页 |
| `order` | `asc` 或 `desc` |
| `chat_type` | `private` 或 `group` |
| `type` | 消息类型 |

响应：

```json
{
  "items": [
    {
      "sort_seq": 123,
      "server_id": 456,
      "msg_type": 1,
      "sub_type": 0,
      "sender": "sender-id",
      "sender_display_name": "发送者",
      "talker": "conversation-id",
      "talker_display_name": "会话名称",
      "create_time": 1797400000,
      "status": 0,
      "direction": "incoming",
      "snippet": "消息正文或可读内容"
    }
  ],
  "paging": {
    "limit": 50,
    "offset": 0,
    "returned": 1,
    "has_more": false,
    "total": 1
  },
  "stats": {}
}
```

## Search

```http
GET /api/v1/search
```

参数：

| 参数 | 说明 |
| --- | --- |
| `q` | 必填搜索关键词 |
| `limit` / `offset` | 分页 |
| `since` / `until` | 时间范围 |
| `chat_type` | `private` 或 `group` |
| `in` | 指定会话名称、wxid 或群聊 ID |
| `from` | 指定发送者名称或 wxid |
| `from_me` | `1` 仅本人发送，`0` 排除本人发送 |
| `order` | `asc` 或 `desc` |
| `count_by` | `talker`，按会话汇总命中数 |

`from` 与 `from_me=1` 不能同时使用。

## SSE

```http
GET /api/v1/events
Accept: text/event-stream
```

只把 `event: message` 显示为聊天消息。

```json
{
  "type": "message",
  "talker": "conversation-id",
  "talker_display_name": "会话名称",
  "messages": [
    {
      "sort_seq": 123,
      "server_id": 456,
      "msg_type": 1,
      "sub_type": 0,
      "sender": "sender-id",
      "sender_display_name": "发送者",
      "talker": "conversation-id",
      "create_time": 1797400000,
      "status": 0,
      "direction": "incoming",
      "snippet": "消息正文"
    }
  ],
  "anchor_sort_seq": 123
}
```

还需要处理：

- `heartbeat`
- `session`

## 去重标识

稳定标识由以下字段组合：

- account
- talker
- server_id
- sort_seq
- create_time
- msg_type
- sub_type
- sender
- snippet

## 恢复规则

- 启动和重连时读取最后消息时间与最后对账时间。
- 从二者较大值向前回看 60 秒。
- 通过 timeline `order=asc` 分页回补。
- 去重后原子更新最后对账时间。
- SSE 心跳每 30 秒触发一次小窗口回补。
