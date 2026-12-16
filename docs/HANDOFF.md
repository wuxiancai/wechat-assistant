# 项目交接

2026-12-16 13:55:00（上海时间）`wx-cli key extract` 已成功取得当前新账号的 raw key，真机实时读取可用。已在当前项目实现 `wechat-assistant`：基于本机 `wx-cli server` 的 timeline + SSE，完成消息规范化、60 秒回补、稳定去重、原子游标、7 天保留、断线重连和按账号隔离。真实服务验证了 10 分钟窗口 174 条事件落盘与清理；服务未运行时 `snapshot` 可自动启动。当前交付为 CLI，不含菜单栏 GUI、发送或模型调用。详见[实时助手](ASSISTANT.md)与[验证记录第十三节](MAC-SOURCE-VALIDATION.md#13-wx-cli-实时助手)。
