# WeChatAssistantGUI

macOS SwiftUI 菜单栏应用工程目录。

## 计划结构

```text
WeChatAssistantGUI.xcodeproj
Sources/
  App/
  Models/
  Networking/
  Store/
  Views/
Resources/
  Backend/
Tests/
```

## 实现顺序

1. 创建 macOS 14+ App 与 MenuBarExtra。
2. 实现 `HealthClient`、`TimelineClient`、`SSEClient`。
3. 实现消息模型、去重、筛选和恢复游标。
4. 实现消息流、筛选栏、搜索、详情和连接状态。
5. 实现后端版本检查与启动管理器。
6. 添加单元测试和本机 API 集成测试。

## 约束

- 只访问 `http://127.0.0.1:9100`。
- 不直接访问微信数据。
- 不提供发送、回复或修改能力。
- 不在日志中记录聊天正文。
- 不删除或修改 `backend`、`docs`、`third_party`。
