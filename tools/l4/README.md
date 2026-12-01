# L4：内核层工具参数自动修复

这是四层恢复方案的第 4 层。前三层保持不变：

- L1 App 自动续跑（`chat_page.dart`）；
- L2 带证据的修复提示；
- L3 网关结构化 `session.error`。

L4 修的是根因：工具参数 JSON 解析失败时，`@deepseek-ai/dsh-agent-loop` 不再让整轮直接失败，而是在同一个 step 内把失败降级成一次工具错误，模型可以立即重发。

## 1. 行为

原始 rc.1 行为：

```text
模型流式输出 tool_call（参数是 {"a":1}{"a":2} 或截断）
  -> dsh-llm-pi-ai 无法唯一化，抛 MALFORMED_RESPONSE
  -> agent loop 结束 turn，tool_call 不进入历史，也没有 tool_result
  -> App 只能等 turn error 后由 L1 续跑
```

打补丁后的行为：

```text
解析失败
  -> 不执行任何工具
  -> 追加合成 assistant/message，带原始 tool_call（坏参数替换为 "{}"）
  -> 为每个 call 追加 tool/call + isError tool/result，
     error.name = ToolArgumentRepair，正文说明原因和修复要求
  -> 同一 step 继续请求模型
  -> 模型重发合法参数，正常执行
```

要点：

- 畸形的参数永远不会进入工具执行器；
- 同一 assistant 消息里如果有合法兄弟 call，也一并标记为未执行，避免“一半执行、一半重试”的副作用；
- 每个 turn 默认最多修复 2 次；超限才按原逻辑结束本轮，L1 再兜底；
- 预算在每次新 turn 开始时清零；
- 只处理工具参数类错误（`MALFORMED_RESPONSE` / `MULTIPLE_JSON` / `TRUNCATED` / `INVALID_TOOL_ARGS` / `INVALID_JSON`），普通文本流损坏、鉴权、配额错误不受影响；
- `max-tokens` 截断也覆盖：参数没生成完时适配器不抛解析错误，而是把 tool call 丢弃并结束为 `max-tokens`；补丁从原始 attempt 流重建未完成的 call，同样以 `{}` 占位并回灌 `TRUNCATED`，纯文本截断不受影响；
- 合成消息里的坏参数是 `"{}"`；解析错误的原始流在 `assistant/attempt`，max-tokens 的原始流在合成消息的 `stream`，便于排查。

## 2. 应用

补丁修改的是运行时里已发布的编译产物：

```text
<runtime>/node_modules/@deepseek-ai/dsh-agent-loop/lib/index.js
```

在打包 `dsh-runtime.zip` 之前执行（二选一，脚本会自动找包）：

```powershell
python tools\l4\patch_dsh_agent_loop.py G:\dsh-runtime-build
# 或
python tools\l4\patch_dsh_agent_loop.py G:\dsh-runtime-build\node_modules\@deepseek-ai\dsh-agent-loop
```

命令说明：

```powershell
python tools\l4\patch_dsh_agent_loop.py <path> --check   # 只检查锚点和是否已打补丁
python tools\l4\patch_dsh_agent_loop.py <path>           # 打补丁，首次会写 lib/index.js.dsh-l4.bak
python tools\l4\patch_dsh_agent_loop.py <path> --revert  # 从 .bak 还原
```

脚本是幂等的：已打补丁时直接返回 `already patched`。锚点不匹配会以退出码 3 失败，不会写坏文件。备份文件 `.dsh-l4.bak` 不会被打进运行时 zip。

打包时建议加保护，确保 zip 里真的是打过补丁的运行时：

```powershell
python tools\zip_runtime.py --require-l4 G:\dsh-runtime-build `
  app\android\app\src\main\assets\dsh-runtime.zip
```

然后递增 `DshRuntime.RUNTIME_VERSION`（当前源码为 `dsh-0.2.2-rc.1-android-54`），重新构建 APK。设备只在版本字符串变化时重新解压运行时。打包时还应同时加 `--require-protected-plugins`（见 `tools/patch_official_bundles.py`），确保 gateway 保护补丁也在 zip 内。

> 重新安装/覆盖 `node_modules` 会丢掉补丁。每次重建运行时依赖后都要重新执行一次 `patch_dsh_agent_loop.py`，再用 `--require-l4` 打包。

## 3. 验证

对打包用的运行时目录直接跑：

```powershell
node tools\l4\verify_l4.mjs G:\dsh-runtime-build
```

如果该目录缺少验证所需的开发包（例如 `dsh-tool-executor-native`），建一个临时 lab：

```powershell
mkdir G:\dsh-l4-lab
cd G:\dsh-l4-lab
npm init -y
npm install @deepseek-ai/cordis@~4.1.0 `
  @deepseek-ai/dsh-agent@0.2.2-rc.1 `
  @deepseek-ai/dsh-agent-loop@0.2.2-rc.1 `
  @deepseek-ai/dsh-brand@0.2.2-rc.1 `
  @deepseek-ai/dsh-llm@0.2.2-rc.1 `
  @deepseek-ai/dsh-session@0.2.2-rc.1 `
  @deepseek-ai/dsh-session-projection@0.2.2-rc.1 `
  @deepseek-ai/dsh-system-prompt@0.2.2-rc.1 `
  @deepseek-ai/dsh-tools@0.2.2-rc.1 `
  @deepseek-ai/dsh-tool-executor-native@0.2.2-rc.1
python G:\dsh-harness-mobile-work\tools\l4\patch_dsh_agent_loop.py .
node G:\dsh-harness-mobile-work\tools\l4\verify_l4.mjs .
```

期望输出 11 个 `PASS`，最后一行 `All L4 checks passed.`：

1. 畸形 -> 修复 -> 合法重发只执行一次；
2. 连续 3 次畸形，2 次修复后本轮报错；
3. `DSH_TOOL_ARG_REPAIR=0` 完全关闭；
4. 非工具类 `MALFORMED_RESPONSE` 不被修复；
5. 流内 `finish(error)` 路径也能修复；
6. 合法/畸形混合批次不会被部分执行；
7. 预算按 turn 重置；
8. `DSH_TOOL_ARG_REPAIR_MAX=1` 生效；
9. `max-tokens` 截断的 tool call 不执行，回灌 `TRUNCATED` 后继续；
10. 纯文本 `max-tokens` 保持原来的结束原因；
11. max-tokens 修复同样受单 turn 预算限制。

## 4. 开关与回滚

| 变量 | 默认 | 说明 |
|---|---|---|
| `DSH_TOOL_ARG_REPAIR` | 开启 | `0` / `false` 关闭 L4，回到 rc.1 原始行为 |
| `DSH_TOOL_ARG_REPAIR_MAX` | `2` | 单 turn 最大修复次数；`0` 等同关闭 |

Android 上 Host 进程的环境变量在 `DshRuntime.buildEnvironment()` 里组装。若需要在设备上应急关闭，可在这里注入上述变量后重启 Host（当前源码没有做设置项，默认开启）。

彻底回滚：

```powershell
python tools\l4\patch_dsh_agent_loop.py G:\dsh-runtime-build --revert
```

或者删除 `node_modules` 后重新安装依赖。回滚后请同时把 `RUNTIME_VERSION` 改成新的字符串，确保设备重新解压。

## 5. 与 L1/L3 的边界

- L4 成功时，turn 不结束，不会产生 `session.error`；App 的自动续跑不会介入，用户只在工具行看到一条 `ToolArgumentRepair` 错误。
- L4 预算耗尽时按原始结局结束：解析错误为 `MALFORMED_RESPONSE`，L3 仍会给出 `recoverable:true` 和 `failure.tool_arguments`，L1 还可以再续跑一次；max-tokens 截断则保持 `max-tokens`，不会产生 `session.error`，App 不会自动续跑。
- L4 不处理 `UNKNOWN_TOOL`、权限拒绝、用户取消、鉴权失败、配额不足；这些不是参数修复能解决的问题。

## 6. 已知限制

- 修改的是 rc.1 的编译 bundle，不是上游源码；升级 DSH 版本后补丁的锚点会变，`--check` 会失败，需要重新适配。
- 合成 assistant 消息里坏参数是 `"{}"`，仅用于满足 provider 的 `tool_use` / `tool_result` 配对；真实原始参数在解析错误的 `assistant/attempt` 事件或 max-tokens 合成消息的 `stream` 里。
- 混合批次采取保守策略：只要有一个 call 非法，同批合法 call 也不执行，由模型重发。
- 补丁没有指标上报；诊断依赖 `tool/result.error.name === "ToolArgumentRepair"` 和网关日志。
