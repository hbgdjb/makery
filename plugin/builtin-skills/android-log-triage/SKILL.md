---
name: android-log-triage
description: 排查 DSH Mobile 本机运行时问题：读取 host.log、检查 3080/9450 端口、定位启动失败、配对/TLS、插件安装和会话流中断。
version: 1
---

# 何时使用

用户报告「App 连不上本机 DSH」「Host 启动失败」「模型不回复」「插件装不上」「网关 9450 不通」时使用。先收集证据，再给结论；不要一上来就重启或删除运行时。

# 关键路径

- `DSH_HOME` 指向 App 私有的 `files/dsh/runtime/home/.dsh`。
- Host 主日志：`$HOME/../../host.log`（即 `files/dsh/host.log`）。
- 插件安装日志：`$HOME/../../pnpm-install.log`（存在时）。
- 运行时目录：`$HOME/../../runtime`，Host 配置：`$HOME/../../runtime/home/.dsh`。
- 网关状态目录：`$HOME/../../runtime/home/.dsh/mobile-gateway`（`devices.json`、`audit.jsonl`、`local-connect.json`）。

# 第一步：看日志

```bash
tail -n 200 "$HOME/../../host.log"
grep -n -i "error\|warn\|fail" "$HOME/../../host.log" | tail -n 80
```

关注：

- `EADDRINUSE`：3080 / 9450 / 9451 被占用，通常是上一个 Host 子进程没退；
- `Timeout waiting for gateway` / 120 秒启动超时：profile 加载失败，常见是 `package.json` 损坏或插件依赖装不上；
- `Unexpected token` / `JSON`：`plugin/package.json` 被写入 BOM 或截断；
- `corrupt session log`：会话日志损坏，记下 session id，不要直接删库；
- `MALFORMED_RESPONSE` / `TRUNCATED`：模型工具参数问题，属于可恢复错误。

# 第二步：检查端口

没有 `curl`/`ss` 时用 Node：

```bash
node -e "const net=require('net');for(const p of [3080,9450,9451]){const s=net.connect(p,'127.0.0.1');s.on('connect',()=>{console.log(p,'OPEN');s.destroy()});s.on('error',e=>console.log(p,e.code))}"
```

- 3080 是 DSH Web，9450 是网关 WSS（手机 App 用），9451 是配对面板。
- 9450 不通但 3080 通：网关插件没加载或端口冲突。
- 两个都通但 App 仍连不上：检查 `local-connect.json` 的 fingerprint 与网关证书是否一致，以及是否有 `adb forward` 把 9450 劫持到别的机器。

# 第三步：检查进程与配置

```bash
ps -A | grep -E "node|dsh" | head
ls -l "$HOME/../../runtime/home/.dsh/mobile-gateway/"
node -e "const fs=require('fs');const p='$HOME/../../runtime/home/.dsh/mobile-gateway/local-connect.json';console.log(fs.existsSync(p)?fs.readFileSync(p,'utf8'):'missing')"
```

不要打印 `devices.json` 里的 token 哈希之外的内容，也不要把证书私钥或配对码贴进回答。

# 常见问题对照

| 现象 | 可能原因 | 处理 |
|---|---|---|
| App 一直停在配对页 | 本机 Host 未就绪 / token 失效 | 等 Host 启动完成；仍失败时在 App 设置里重启本机 DSH，再重新连接 |
| 9450 拒绝连接 | 网关插件被禁用、端口被占 | 检查 `cordis.patch.yml` 是否含 gateway、`ps` 找占用进程 |
| 3080 打不开 | Web 服务未启动或端口冲突 | 看 host.log 的启动段，不要只重启 App |
| 插件安装卡住 | pnpm 下载慢/离线 | 看 `pnpm-install.log`；改用索引安装或插件中心里的重试 |
| 回复中途停止 | 模型流/工具参数错误 | 看 `MALFORMED_RESPONSE`、`TRUNCATED`；App 会自动修复，最多 2 次 |
| 后台一段时间后断流 | vivo 冻结后台 | 引导用户关闭「暂停执行已缓存的应用」并允许后台高耗电 |

# 报告格式

给用户的结论按下面四段写，控制篇幅：

1. **现象**：一句话复述。
2. **证据**：日志行号/关键片段、端口结果。
3. **判断**：最可能的原因；不确定就说不确定。
4. **建议**：最多 3 个动作，按风险从低到高排序；涉及重启、删除、卸载时先征求用户同意。

不要在排查过程中修改 `devices.json`、删除会话日志或清空运行时目录。
