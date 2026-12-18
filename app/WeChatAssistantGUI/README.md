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
2. 实现后端版本、系统条件、微信状态和服务状态检测。
3. 实现首次设置向导、阻塞式修复步骤和重新检测。
4. 实现 `HealthClient`、`TimelineClient`、`SSEClient`。
5. 实现消息模型、去重、筛选和恢复游标。
6. 实现消息流、筛选栏、搜索、详情和连接状态。
7. 实现后端启动管理器和服务复用。
8. 添加单元测试和本机 API 集成测试。

## 构建

开发环境需要 Xcode 和 XcodeGen。仓库内置固定版本
`vendor/wx-cli/0.7.4/wx-cli`，全新克隆后可直接构建和打包。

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

正式打包并覆盖 `app/wechat_assistant.app`：

```sh
./Scripts/package_app.sh
```

打包脚本会在临时目录验证并签名，然后整包替换 `app/wechat_assistant.app`，不合并旧包文件。脚本会自动查找本机 Apple Development 证书；找不到时使用本机临时签名。个人 Apple ID 证书不具备 Developer ID 公证，用户首次打开时需要按 [使用说明](../使用说明.md) 完成 macOS 授权。

最终 App 路径：

```text
app/wechat_assistant.app
```

`prepare_backend.sh` 按 `WXCLI_BINARY_PATH`、仓库内置
`vendor/wx-cli/<version>/wx-cli`、PATH 的顺序选择后端，复制到 App
Resources 后按 `backend/version.json` 校验 SHA-256。只有开发调试需要
覆盖固定后端时才设置 `WXCLI_BINARY_PATH`。Release 打包不得从网络临时下载后端。

## 当前实现

- 菜单栏入口和独立主窗口
- health、timeline、search 和 SSE 客户端
- 断线重连、60 秒回补和稳定 ID 去重
- 私聊、群聊、消息类型、会话和搜索筛选
- 搜索框支持英文或中文逗号分隔多个条件，并按 AND 同时匹配消息正文
- 搜索时间默认最近 1 天，支持预设范围以及“2小时、两天、1天12小时”等自定义时长
- 同一发送者重复发送的相同文本只保留最新一条
- 4 条件群消息自动匹配、AND/OR、同义词和规则持久化
- 消息列表、详情检查器、关闭按钮、复制正文
- 点击群名、私聊对象或发送者名称可复制去掉 ID 后缀的名称
- 消息正文支持鼠标选中后自动复制到剪贴板
- 多开微信进程发现、活跃账号映射和顶部账号下拉；默认在当前窗口切换账号
- 勾选「在新窗口打开」后，新账号在独立窗口显示，原窗口保持不变；再次选择已打开的账号会前置对应窗口
- 左侧买方、右侧卖方使用相同的筛选和搜索配置，各自独立保存自动匹配规则并独立显示消息
- 每个账号独立的消息流、SSE 连接、去重游标和未读数
- 复用兼容的 `127.0.0.1:9100` 服务，额外账号使用 `9101...9199`
- 后端版本校验、安装、服务复用和健康检查
- 首次缺少密钥时点击“打开微信登录”即可自动准备登录环境，微信短暂重启后按提示登录
- SIP、Developer Tools、用户组、LLDB、Python、微信状态向导和完整操作教程
- 未就绪时阻止显示消息

当前版本为 `1.0.0`，已包含 App 图标。发布物使用个人 Apple ID 的 Apple Development 证书签名，未做 Developer ID 公证；用户首次打开和系统授权步骤见 [使用说明](../使用说明.md)。

## 约束

- 只访问 `http://127.0.0.1:9100...9199` 的本机服务。
- 不直接访问微信数据。
- 不提供发送、回复或修改能力。
- 不在日志中记录聊天正文。
- 不删除或修改 `backend`、`docs`、`third_party`。
