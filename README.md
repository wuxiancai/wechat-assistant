# 微信本地消息读取器（macOS）

命令行工具。只读取本机授权的微信 4.x 格式消息分片。支持普通 SQLite、交互口令和 SQLCipher 4 raw key。密钥可运行独立 `wxkey` 初始化，也可从 `wxkit` TSV、`wx-cli` JSON/Keychain 导入；通过数据库首页 HMAC 验证后存入本项目自己的 macOS Keychain 记录。读取器不修改已读状态、不联网、不提供发送功能。完整边界见[密钥管理说明](docs/KEY-MANAGEMENT.md)，本机实测情况见[验证记录](docs/MAC-SOURCE-VALIDATION.md#10-keychain-密钥库与-raw-key-读取)。

## 首次取得本机数据库密钥

先列出本机库，编号只按账号目录排序：

```sh
./wechat-local --list
```

推荐用固定版本源码构建独立采集器。构建本身不会启动或修改微信：

```sh
./scripts/build_wxkey.sh
```

构建脚本会应用[运行时盐表修复](third_party/wxkey/runtime-salt.patch)并先运行上游测试。该修复处理影子多账号、动态 DB 盐表和延迟 PBKDF 回验；微信 4.2.1 目前仍存在 PBKDF salt 与持久化 DB salt 不匹配，不能据此宣称真实取钥可用。

确认编号后运行原版进程扫描。该路径只读取当前已经登录的微信进程，不启动影子微信、不重新登录、不修改客户端。官方微信的 Hardened Runtime 可能拒绝进程读取；此时命令会直接失败，不能为了绕过限制再启动第二会话。

```sh
./wechat-local --store 1 --key-init
```

如果原版进程扫描被系统拒绝，可导入已有授权密钥。`--key-import` 参数可以是 `wxkit keys sync --from` 使用的 TSV、`wx-cli` 的 `config.json`，或固定字符串 `wx-cli` 表示读取 wx-cli 自己的 Keychain 记录：

```sh
./wechat-local --store 1 --key-import "/本机授权/keys.tsv"
./wechat-local --store 1 --key-import "/本机授权/config.json"
./wechat-local --store 1 --key-import wx-cli
```

检查覆盖或删除本项目保存的记录：

```sh
./wechat-local --store 1 --key-status
./wechat-local --store 1 --key-forget
```

密钥按数据库 salt 绑定。微信重建数据库导致 salt 变化后，旧记录会显示缺失；重新初始化或导入即可。原始密钥不会输出到 stdout/stderr，也不会通过命令参数传给子进程。本项目不会删除 `wxkey` 生成的 `~/.config/wxcli/config.json`，因为它可能被其他工具共用；该明文口令文件仍由原工具的安全设置管理。

## 使用

当前项目已经安装依赖。首次在新环境中使用时，以 Python 3.12 执行下面的命令。安装依赖需要可用的软件包来源。

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
```

查看本机默认微信位置的分片数量和文件头检测结果。编号按目录排序，不代表当前登录账号。目录变化后请重新确认编号。

```sh
./wechat-local --list
```

使用一个已授权的本地消息目录或单个分片。目录只读取 message_数字.db，排除索引、媒体和业务库。请使用本地磁盘，避免网络挂载或云同步目录。将下方路径换成你的本机路径；标准本机位置可直接用 `--store`，Keychain 会按账号目录自动匹配。

```sh
./wechat-local --source "/本机消息目录" --recent 20 --show-text
./wechat-local --source "/本机消息目录" --follow --show-text
```

- `--store 1` 可以替代 `--source 路径`。已有 Keychain 或导入密钥时无需再传口令；临时归档仍可加 `--encrypted` 在交互终端输入。微信登录密码不能代替数据库密钥。
- 默认输出逐条时间、会话类别、方向、类型编号和解码状态。`--show-text` 在交互终端额外显示聊天与发送者账号、正文和位置。可用 `--self-id` 指定本人的微信内部 ID，否则方向标为 unknown。direct 表示非群会话，未核验好友关系。
- `--recent` 从各表按时间合并最近 1 至 200 条，不改进度。`--follow` 首次启动从当前记录末尾开始，每秒检查文件变动，按表内递增的 local_id 读取后续记录。按 Ctrl+C 退出。重启时使用相同来源路径和本人 ID 续读。
- 如果原定位行被删除或修改，或历史分片缺失，程序暂停并保留原进度。恢复来源后重启。确认可以放弃未读增量时才用 `--follow --reset` 从当前末尾重新开始。
- 每个会话保留最近 256 个非零服务器消息编号以识别跨分片副本。相同文本独立新增会保留。输出过程中异常退出，最后一批可能重放。不跟踪旧行的原地编辑，不保证捕获编号倒退的插入、已删除记录或未同步到本机的消息。
- 消息正文只在处理和显示时解码，进度保存于 `.local-reader/`，包含分片文件名、表名和编号等位置数据。扫描时在其中临时复制数据库和 WAL，正常退出自动清理临时副本。异常终止可能遗留副本，请保护该目录。每批按分片检查一致性，多个分片之间不存在统一事务。

## 实时助手

本机已安装的 `wx-cli` 成功取钥后，可使用[本地实时助手](docs/ASSISTANT.md)：

```sh
./wechat-assistant status
./wechat-assistant snapshot --since 24h --limit 20 --format text
./wechat-assistant follow --format text
./wechat-assistant events --since 24h --format text
```

助手通过 `wx-cli` 的本机回环 HTTP/SSE 服务获取逐条消息，默认保存最近 7 天到 `~/Library/Application Support/wechat-assistant/`。它不发送消息，不启动影子微信，不提取密钥，也不修改微信数据。首次 `follow` 默认从当前时点开始；历史回补使用 `--backfill` 或 `snapshot --save`。

## 验证

`./scripts/verify.sh` 检查依赖并用合成数据库运行回归测试，不需要登录微信。[代码复用与许可](third_party/README.md)。

## 不使用数据库口令时读取本机聊天图片

macOS 上可使用本机 Swift 和 [Apple Vision](https://developer.apple.com/documentation/vision/recognizing-text-in-images) 处理明确指定的本地图片。请只截取需要核验的正文区域。

```sh
./wechat-local --image "$HOME/Desktop/wechat-test.png"
./wechat-local --image "$HOME/Desktop/wechat-test.png" --show-text
```

默认只返回文字区域数和字符数。第二条命令仅在本机交互终端展示识别文本。不会主动截屏、访问剪贴板、联网或保存识别结果。处理的是图片上的可见文字，可能有识别误差。区域数不能代表消息条数，无法由此得知消息标识、补读历史或监听全部会话。
