# Security

MAKERY 在手机上运行一个带文件、命令、网络工具的 Agent。应按“具有文件、命令与网络权限的本地自动化工具”对待，而不是普通聊天应用。

## 当前状态

- 最新源码基线：`1.8.0` / build `2026120108` / gateway `0.1.54` / runtime `android-96`。
- 2026-11-30 的静态审计发现两个 Critical：
  1. Android 非完全访问模式没有真正的文件系统隔离，`bash` 可绕过“只读/工作区可写”；
  2. 模型 API Key 存在 Agent 可读路径，且 `web_fetch` 可无审批外发。
- **P0 已在 1.7.1 / build 2026113009 修复**：非完全模式 `bash` fail-closed；Key 用 Android Keystore AES-256-GCM；`read`/`glob`/`grep` 加凭据路径 denylist；`web_fetch` 需审批、查询串脱敏、拒绝 loopback/private/link-local 字面地址；权限文案改为真实语义。
- **仍未完成（审计 P1/P2）**：Agent loop 运行期总预算（步数/时间/Token/工具调用）、子会话权限继承、独立 runtime 进程与 turn 续跑、插件/扩展隔离。
- 远程模式当前关闭；特别版内置 Key 可被提取，**不要公开分发**。
- arm64 真机（vivo）仍未系统验收。

完整报告：[`research/security/agent-audit-20261130/report.md`](research/security/agent-audit-20261130/report.md)。

## 使用建议

1. 不要在“完全访问”模式下运行不可信插件/提示词。
2. 不要把模型 Key、设备令牌、`local-connect.json`、`.device.json` 放进工作区或截图。
3. 只从可信来源安装插件；默认只允许 registry 索引来源。
4. 发现安全问题：优先通过 GitHub Security Advisory / 私信维护者，不要在公开 issue 里贴 Key、设备信息或可直接利用的 payload。

## 不在范围内

- 模型回答质量、provider 侧行为、插件市场供应链、真实 vivo 冻结/RTO 测量。
- 本项目没有做过生产级渗透测试；审计是静态源码/配置审计，Critical 为“静态可达路径”，未在真实设备执行攻击。
