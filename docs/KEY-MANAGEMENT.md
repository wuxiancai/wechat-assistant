# 数据库密钥管理

2026-12-16 11:38:00（上海时间）

本项目只读取本人有权访问的本机微信消息库。数据库访问权与消息查询分开：没有通过当前数据库首页 HMAC 校验的密钥不会写入 Keychain。

## 1. 支持的密钥格式

| 来源 | 本项目处理方式 |
| --- | --- |
| [wxkey](https://github.com/r266-tech/wxkey) `bootstrap` | 固定提交构建后由用户显式运行；读取 `~/.config/wxcli/config.json`，逐 salt 验证后迁入本项目 Keychain |
| [wxkit](https://github.com/liusheng22/wxkit) TSV | 每行 `相对路径<TAB>raw/passphrase<TAB>64 位十六进制密钥`；`passphrase` 先按 SQLCipher 4 的 256000 轮 PBKDF2 规范化 |
| [wx-cli](https://github.com/r266-tech/wx-cli) JSON | 读取 `db_root`、`wxid` 和 `keys`，要求账号目录一致 |
| wx-cli Keychain | 服务名 `com.r266.wechat-cli.runtime-keys.v1`，仅在显式 `--key-import wx-cli` 时访问 |
| 本项目 Keychain | 服务名 `com.wuxiancai.wechat-local.runtime-keys.v1`；记录按账号目录哈希定位 |

本项目 Keychain 记录保存每个数据库 salt 对应的 32 字节 post-KDF raw key。读取时使用 SQLCipher 的 `x'<key><salt>'` 形式，不保存明文密钥文件。

## 2. 初始化

固定版本采集器：

```sh
./scripts/build_wxkey.sh
./wechat-local --store 1 --key-init
```

`--key-init` 不会自动运行。用户执行后，`wxkey bootstrap` 可能：

- 短暂退出并重新打开微信；
- 创建并 ad-hoc 签署微信临时副本；
- 请求一次本机管理员密码并存入 wxkey 自己的 Keychain 项；
- 在微信 4.2+ 的临时客户端中要求用户确认登录。

这些属于高影响客户端操作。无法统计其账号风控结果，也不应把已取得本机密钥理解为腾讯授权。SIP 不应关闭。

`wxkey` 会把原始 key map 写入 `~/.config/wxcli/config.json`。本项目只读取、校验并把有效项写入自己的 Keychain，不删除或改写上游配置，因为该文件可能同时供 `wxkey`、`wx-cli` 使用。其明文敏感性和清理责任仍属于相应工具。

## 3. 离线导入

导入前仍要先选择目标库：

```sh
./wechat-local --list
./wechat-local --store 1 --key-import "/本机授权/keys.tsv"
```

TSV 的 `db_root` 由当前选择库反推，相对路径必须位于该账号的 `db_storage/` 内。JSON 的 `db_root` 必须与当前账号目录一致。错误路径、符号链接、错误 salt 和不通过首页校验的密钥都会被拒绝。

已有 wx-cli 运行时 Keychain 时可显式导入：

```sh
./wechat-local --store 1 --key-import wx-cli
```

macOS 可能要求授权当前 Python 程序访问该条目。本项目不输出条目内容。

## 4. 检查与轮换

```sh
./wechat-local --store 1 --key-status
./wechat-local --store 1 --recent 20 --show-text
./wechat-local --store 1 --follow --show-text
```

`--key-status` 只输出消息分片总数、已验证覆盖数和缺失数，不输出 salt 或密钥。微信更新、数据库重建或 salt 轮换后，旧记录会失效；重新执行 `--key-init` 或导入新密钥。

删除本项目记录：

```sh
./wechat-local --store 1 --key-forget
```

该命令不删除 wxkey 保存的管理员凭据，也不删除 wx-cli 或 wxkit 自己的记录。需要清理那些项目时使用它们各自的卸载或清理命令。

## 5. 已知边界

- 本轮只用合成 SQLCipher 4 数据库验证 raw key、WAL 和 Keychain 回读；未执行真实微信 `wxkey bootstrap`。
- `wxkey` 上游声明支持微信 4.2+，本机是 4.2.1（270645），但真实取钥覆盖仍需用户授权初始化后实测。
- `--follow` 依赖微信已同步到本机 Mac 的消息。Mac 关机、退出登录或微信未同步期间的内容只能在本机库补齐后读取。
- 多个消息分片之间没有统一事务。读取器每批检查来源一致性，异常退出时最后一批可能重放。
- 本工具不提供自动回复、发送、修改消息库、联网上传或模型调用。
