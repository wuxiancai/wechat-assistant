# 本地读取经验

2026-12-16 11:14:21（上海时间）

- 本机 cp 拒绝同时指定 -c 和 -X。使用 -c 并在 macOS 上执行实际入口测试 test_native_copy_and_reader，避免只测内部解析函数。
- 回补旧消息时，编号 2 的时间可以早于编号 1。最近一条按编号选会误返回 2。按时间查询展示顺序，按本地编号推进增量；test_recent_orders_by_time 和 test_backdated_batch_and_anchor 分别覆盖两个用途。
- 子进程测试曾把缓冲读取与 communicate 混用，丢掉已预读的输出，导致 20 条群聊只计到 17 条。test_follow_process_and_restart 改成无缓冲管道，在读取进度已落盘后停止监听，再统计全部输出。

以上测试统一由 `./scripts/verify.sh` 执行。

2026-12-16 11:52:00（上海时间）

- 官方微信的 Hardened Runtime 会拒绝普通用户读取原版进程内存，`task_for_pid` 返回 `kr=5`。上游 `wxkey bootstrap` 的替代路径是启动影子微信并重新登录；这会形成第二会话，账号风控无法承诺，用户已明确拒绝。
- 数据库取钥不能把影子登录作为自动回退。`--key-init` 现在只扫描当前已登录原版微信且禁用提权，失败即停止；后续若需要高风险替代路径，必须作为新的、显式的人工决策，不得静默扩大操作范围。

以上测试统一由 `./scripts/verify.sh` 执行。

2026-12-16 11:40:02（上海时间）

- Security.framework 的 `errSecItemNotFound` 不是空记录。若把 OSStatus 项不存在和成功后回读的空数据都映射为 `None`，`SecKeychainFindGenericPassword` 未返回数据时会误构造空 JSON。`MacOSKeychain.load` 现在先单独处理 item-not-found；真实 Keychain 创建、更新、回读、删除由 `test_native_keychain_missing_create_update_delete` 覆盖。
- Keychain 升级不应先删旧项再新增。新项写入失败会丢失仍可用的旧密钥；本项目改用 `SecKeychainItemModifyContent` 原位更新，失败时保留旧记录，再由 KeyStore 回读确认内容一致。

以上测试统一由 `./scripts/verify.sh` 执行。
