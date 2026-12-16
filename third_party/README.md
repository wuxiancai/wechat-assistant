# 第三方代码说明

以下代码均按 MIT 许可使用。两份许可原文及作者声明保存在各自子目录。没有安装上游客户端或执行它们的安装和账号初始化流程。

| 固定版本 | 直接复用与移植 |
| --- | --- |
| [r266-tech/wx-cli 的 message_cursor.go](https://github.com/r266-tech/wx-cli/blob/516d732f51744b48a8faf3900e7f73eb58de883a/cmd/wechat-cli/message_cursor.go#L181-L213) · [许可](wx-cli/LICENSE) | 直接使用 findMessageTokenAnchor 的 SQL 条件，见 scripts/local_source.py 的 ANCHOR。适配缺少 server_id 或 sort_seq 的库。移植了定位记录变更时停止推进进度的逻辑。未复制上游消息令牌格式。 |
| [liusheng22/wxkit 的 message.rs](https://github.com/liusheng22/wxkit/blob/80f52fc2c3fb2b583e2d1f5e9af427b1a7d0474a/src/domain/message.rs#L906-L1132) · [许可](wxkit/LICENSE) | 直接使用 visit_shards 的两条 SQL，见 scripts/local_source.py 的 TABLES、SENDERS。将 Progress、baseline、changes 中按表取增量、保留近期服务器编号、归并表头的逻辑移植到 scripts/local_messages.py，改为每批输出成功后持久化进度。 |

本项目沿用原有的 Python 正文解码器与 SQLCipher 驱动。主库和 WAL 的本地副本、显示及进度文件由本项目实现。
