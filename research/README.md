# MAKERY Research Archive

本目录是 MAKERY 的研究、排障与会话档案。它不是 App 的运行时代码，但记录了产品为什么长成现在这样。

## 先读

- [`project-introduction.md`](project-introduction.md)：定位、功能地图、架构、设计语言、发展历程、限制与介绍素材。
- [`session-chronicle.md`](session-chronicle.md)：2026-11-09 → 12-01 共 29 条会话的逐条纪要。
- [`topic-index.md`](topic-index.md)：按问题索引全部专题文档。

## 专题

- `case-studies/`
  - `session-management-and-html-preview.md`：1.3.4 会话工作区/置顶归档 + HTML 预览。
  - `experimental-plugins-android.md`：8 个官方实验 bundle 在安卓上的生效边界。
  - `study-mode.md`：学习模式 1.4.0–1.4.4 的架构与取舍。
  - `session-necrosis.md`：会话坏死五缺口与 1.4.5 修复。
  - `zcode-agent-system.md`：ZCode Agent 机制拆解与 P0/P1/P2 落地。
  - `android-local-agent-freeze.md`：Android 后台冻结机制与社区方案地图。
- `security/agent-audit-20261130/`：2026-11-30 静态安全审计（含 PDF/图与修复状态）。
- `design/`：Allo/寒蝉字体样张、对比图与 OFL 许可。
- `plans/`：M1、过渡、插件系统三份历史计划。

## 说明

- 档案里的 `DSH` / `DSHM` / `DSH Mobile` 是历史名称或上游引擎名；当前产品名是 **MAKERY**。
- 没有收录原始会话导出、`.secrets`、`.device.json` 或本机 token。
- `design/assets/` 的字体为 SIL OFL 1.1；分发时保留许可证与 NOTICE。
- 版本以仓库根 `version.json`、`CHANGELOG.md`、`PROJECT-STATE.md` 为准。
