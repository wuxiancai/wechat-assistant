# WeChat Assistant GUI

macOS SwiftUI 菜单栏应用。GUI 只连接本机回环服务，通过 HTTP 和 SSE 读取跨会话消息；本地数据访问由固定版本 `wx-cli` 后端负责。

```text
微信客户端
  -> 本机微信数据
  -> wx-cli server（127.0.0.1:9100）
  -> HTTP API / SSE
  -> WeChatAssistantGUI
```

## 边界

- GUI 不直接访问、复制或修改微信数据库。
- GUI 不操作微信客户端，不发送消息，不提供自动回复。
- GUI 只连接 `127.0.0.1`，不向外部服务上传消息。
- 聊天正文默认不持久化；只保存筛选、窗口和同步游标。
- App 启动时检查并启动固定版本后端；已经运行的兼容服务直接复用。
- 支持 4 个自定义群消息匹配条件、AND/OR 组合和同义词匹配；规则持久化，但不保存聊天正文。

## 目录

```text
app/WeChatAssistantGUI/    SwiftUI App 工程与测试
backend/                   固定后端版本、生命周期和打包说明
docs/                      产品需求与 API 契约
third_party/               第三方许可
```

## 开发入口

1. 阅读 [产品需求](docs/PRODUCT.md)。
2. 阅读 [API 契约](docs/API.md)。
3. 按 [后端生命周期](backend/README.md) 实现服务检查与启动。
4. 在 `app/WeChatAssistantGUI` 中创建 Xcode 工程。

当前仓库只完成了产品边界、目录和后端接口规划，尚未创建 SwiftUI 工程。
