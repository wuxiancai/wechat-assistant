# Backend Integration

`backend` 只定义 GUI 对系统已安装 `wx-cli` 的版本和运行约定。App 不内置、不复制、不重新签名，也不随安装包分发 `wx-cli` 可执行文件。

## 兼容版本

版本契约见 [version.json](version.json)。当前 GUI 要求用户自行安装 `wx-cli 0.7.4`。

## 查找顺序

App 启动时按以下顺序查找可执行文件：

1. `WXCLI_BINARY_PATH` 指定的绝对路径。
2. `~/.local/bin/wx-cli`。
3. `/opt/homebrew/bin/wx-cli`。
4. `/usr/local/bin/wx-cli`。
5. `~/.cargo/bin/wx-cli`。
6. 当前进程 `PATH` 中的 `wx-cli`。
7. 登录 Shell 执行 `command -v wx-cli` 的结果。

找到后执行 `wx-cli --version`，只接受 `0.7.4`。不再校验二进制 SHA-256，因为二进制由用户独立安装和更新。

## 启动流程

1. 查找并校验系统安装的 `wx-cli`。
2. 执行：

   ```sh
   wx-cli server status --format json
   ```

3. 服务已运行且版本兼容时直接复用。
4. 服务未运行时执行：

   ```sh
   wx-cli server run --poll-ms 1000
   ```

5. 轮询健康接口，直到 `ready=true` 或超时。
6. App 退出时不强制停止服务；由用户显式选择停止，避免多个 GUI 实例互相影响。

## 失败处理

- 未找到 wx-cli、版本不匹配或健康检查失败时，GUI 显示明确诊断。
- App 不自动下载、安装或替换 wx-cli。
- 不自动终止未知版本或未知账号的服务。
- wx-cli 未就绪时保留已有界面和最后一次成功状态。

## 分发边界

- `wechat_assistant.app` 的 Resources 和 Frameworks 中不得包含 `wx-cli`。
- 构建流程不得调用复制、签名或封装 wx-cli 的脚本。
- 用户通过 wx-cli 官方发布渠道或源码自行安装，并负责升级和本地权限确认。
- 构建和测试脚本会检查最终 App 内不存在名为 `wx-cli` 的可执行文件。
