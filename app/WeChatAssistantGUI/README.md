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
Tests/
```

## 实现顺序

1. 创建 macOS 14+ App 与 MenuBarExtra。
2. 实现后端版本、系统条件、微信状态和服务状态检测。
3. 实现首次设置向导、阻塞式修复步骤和重新检测。
4. 实现 `HealthClient`、`TimelineClient`、`SSEClient`。
5. 实现消息模型、去重、筛选和恢复游标。
6. 实现消息流、筛选栏、搜索、详情和连接状态。
7. 实现后端启动管理器和服务复用。
8. 添加单元测试和本机 API 集成测试。

## 构建

开发环境需要 Xcode、XcodeGen 和用户自行安装的 `wx-cli 0.7.4`。

```sh
./Scripts/build_app.sh
```

构建产物：

```text
app/WeChatAssistantGUI/build/DerivedData/Build/Products/Debug/wechat_assistant.app
```

运行全部单元测试：

```sh
./Scripts/test_app.sh
```

构建过程不会把 `wx-cli` 复制到 App Resources。App 启动时会依次检查 `WXCLI_BINARY_PATH`、常见安装位置、当前 PATH 和登录 Shell，再执行 `wx-cli --version` 校验版本。
构建和测试脚本都会检查最终 App 内不存在 `wx-cli`。

推荐安装位置：

```text
~/.local/bin/wx-cli
/opt/homebrew/bin/wx-cli
/usr/local/bin/wx-cli
```

## 当前实现

- 菜单栏入口和独立主窗口
- health、timeline、search 和 SSE 客户端
- 断线重连、60 秒回补和稳定 ID 去重
- 私聊、群聊、消息类型、会话和搜索筛选
- 消息列表、详情检查器、复制正文
- 系统 wx-cli 发现、版本校验、服务复用和健康检查
- SIP、Developer Tools、用户组、LLDB、Python、微信状态向导
- 未就绪时阻止显示消息

发布前仍需补齐 App 图标、Developer ID 签名、公证和 DMG 打包。

## 约束

- 只访问 `http://127.0.0.1:9100`。
- 不直接访问微信数据。
- 不内置、复制或分发 wx-cli。
- 不提供发送、回复或修改能力。
- 不在日志中记录聊天正文。
- 不删除或修改 `backend`、`docs`、`third_party`。
