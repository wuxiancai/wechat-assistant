# 第三方代码说明

以下代码均按 MIT 许可使用。许可原文及作者声明保存在各自子目录。本项目不自动执行上游初始化；`scripts/build_wxkey.sh` 只构建固定提交，真实初始化必须由用户显式运行 `--key-init`。

| 固定版本 | 直接复用与移植 |
| --- | --- |
| [r266-tech/wx-cli 的 message_cursor.go](https://github.com/r266-tech/wx-cli/blob/516d732f51744b48a8faf3900e7f73eb58de883a/cmd/wechat-cli/message_cursor.go#L181-L213) · [许可](wx-cli/LICENSE) | 直接使用 findMessageTokenAnchor 的 SQL 条件，见 scripts/local_source.py 的 ANCHOR。适配缺少 server_id 或 sort_seq 的库。移植了定位记录变更时停止推进进度的逻辑。未复制上游消息令牌格式。 |
| [r266-tech/wx-cli keychain.go](https://github.com/r266-tech/wx-cli/blob/516d732f51744b48a8faf3900e7f73eb58de883a/cmd/wechat-cli/keychain.go) 与 [keystore_darwin.go](https://github.com/r266-tech/wx-cli/blob/516d732f51744b48a8faf3900e7f73eb58de883a/internal/keystore/keystore_darwin.go) | 借鉴 Security.framework 直接读写 generic password、禁止隐式交互、错误脱敏和写入回读；由 scripts/key_manager.py 独立实现。 |
| [liusheng22/wxkit 的 message.rs](https://github.com/liusheng22/wxkit/blob/80f52fc2c3fb2b583e2d1f5e9af427b1a7d0474a/src/domain/message.rs#L906-L1132) · [许可](wxkit/LICENSE) | 直接使用 visit_shards 的两条 SQL，见 scripts/local_source.py 的 TABLES、SENDERS。将 Progress、baseline、changes 中按表取增量、保留近期服务器编号、归并表头的逻辑移植到 scripts/local_messages.py，改为每批输出成功后持久化进度。 |
| [liusheng22/wxkit 的 macOS 密钥采集](https://github.com/liusheng22/wxkit/blob/80f52fc2c3fb2b583e2d1f5e9af427b1a7d0474a/src/platform/macos.rs#L334-L470) | 借鉴临时副本、TSV 模式以及首页 HMAC 后落盘的边界；本项目导入格式兼容 `relative<TAB>mode<TAB>key`。 |
| [r266-tech/wxkey 1.4.11](https://github.com/r266-tech/wxkey/tree/606afbb985d511befedd0f696b18e1215cf9116f) · [许可](wxkey/LICENSE) | 固定源码提交，由 scripts/build_wxkey.sh 构建到被忽略的 `.local-reader/bin/wxkey`。本地 [runtime-salt.patch](wxkey/runtime-salt.patch) 修正影子运行时盐表、多账号聚合、动态刷新和延迟 PBKDF 回验，并增加无密钥参数诊断。补丁仍不能解决微信 4.2.1 当前 PBKDF salt 与 DB salt 不匹配的问题。 |
| [pandorafuture/wx-cli 0.7.4](https://github.com/pandorafuture/wx-cli/tree/6da4a37873186155ca1f20aeffbb3a54ff9e157c) · [许可](pandorafuture-wx-cli/LICENSE) | 作为外部只读后端调用。`wechat-assistant` 复用其 timeline 查询和本机 HTTP/SSE 服务；不复制其 Rust 代码，也不调用发送能力。 |

本项目沿用原有的 Python 正文解码器与 SQLCipher 驱动。主库和 WAL 的本地副本、本项目 Keychain 记录、显示及进度文件由本项目实现。
