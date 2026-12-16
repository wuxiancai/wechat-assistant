# Backend Integration

`backend` 定义 App 如何准备和管理固定版本 `wx-cli`。本次只固定版本和运行约定，不把可执行文件提交到 Git。

## 固定版本

版本信息见 [version.json](version.json)。App 发布时把对应 `wx-cli` 放入 App Resources；本地开发可暂时使用 PATH 中的同版本命令。

## 启动流程

1. 读取 App 内置的 `version.json`。
2. 校验 App Resources 中后端的版本和 SHA-256。
3. 首次启动时把后端原子复制到 `Application Support/WeChatAssistantGUI/backend/<version>/wx-cli`。
4. 后续启动复用已安装副本，并在版本不一致时提示更新。
5. 执行：

   ```sh
   wx-cli server status --format json
   ```

6. 服务已运行且账号一致时直接复用。
7. 服务未运行时执行：

   ```sh
   wx-cli server run --poll-ms 1000
   ```

8. 轮询健康接口，直到 `ready=true` 或超时。
9. App 退出时不强制停止服务；由用户显式选择停止，避免多个 GUI 实例互相影响。

## 失败处理

- 后端缺失、版本不匹配或健康检查失败时，GUI 显示明确诊断。
- 不自动终止未知版本或未知账号的服务。
- 不在 App 启动流程中执行高影响客户端操作。
- 后端未就绪时保留已有界面和最后一次成功状态。

## 打包要求

- 后端二进制随 App 分发并保留 `third_party/pandorafuture-wx-cli/LICENSE`。
- 构建脚本必须校验固定 SHA-256。
- Release 构建不得从网络临时下载后端。
