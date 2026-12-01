# Audit Status（2026-11-30）

- **审计对象**：build `2026112908`（App 1.7.0 / runtime `android-89` / gateway `0.1.49`）。
- **性质**：只读源码/配置静态审计；不是渗透测试，Critical 为“静态可达路径”，未执行真实攻击。
- **P0 修复**：**1.7.1 / build 2026113009 / gateway 0.1.50 / runtime android-92**
  - C-1：Android 非完全访问模式 bash fail-closed（`SANDBOX_UNAVAILABLE`）；
  - C-2：模型/搜索 Key 改 Android Keystore AES-256-GCM；`read`/`glob`/`grep` 加凭据路径 denylist；`web_fetch` 审批 + 查询串脱敏 + 拒 loopback/private/link-local；
  - 权限文案改为真实语义；`ApprovalHost` 修复审批栏不显示。
- **仍未完成（P1/P2）**：
  - Agent loop 运行期总预算（步数/时间/Token/工具调用）；
  - 子会话继承父权限；
  - Host 独立进程与 turn 续跑；
  - 插件/扩展隔离。
- **当前基线**：App 1.8.0 / build 2026120108 / gateway 0.1.54 / runtime android-96；arm64 真机仍待验。

报告正文：[`report.md`](report.md)；PDF：[`report.pdf`](report.pdf)。
