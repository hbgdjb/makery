# MAKERY Engineering Documentation

本目录收录 MAKERY 的工程文档：项目概览、技术专题、安全审计与设计资料。

## 内容

- [`project-introduction.md`](project-introduction.md) — 项目概述、功能地图、架构、设计语言、版本历程、限制与引用素材。
- [`topic-index.md`](topic-index.md) — 按问题索引全部工程文档。
- [`release-notes-1.3.0-1.8.0.md`](release-notes-1.3.0-1.8.0.md) — 1.3.0 → 1.8.0 版本更新摘要。
- `case-studies/` — 六个技术专题：
  - `session-management-and-html-preview.md`：会话工作区/置顶归档与 HTML 预览。
  - `experimental-plugins-android.md`：官方实验性 bundle 在 Android 上的能力边界。
  - `study-mode.md`：学习模式的架构与版本演进。
  - `session-necrosis.md`：会话生命周期故障的五个根因与修复。
  - `zcode-agent-system.md`：ZCode Agent 机制分析与可借鉴项。
  - `android-local-agent-freeze.md`：Android 后台冻结机制与社区方案。
- `security/agent-audit-20261130/` — 2026-11-30 静态安全审计、修复状态与图表。
- `design/` — Allo/寒蝉字体样张、对比图与 OFL 许可。

## 范围与约定

- 不收录原始会话记录、内部计划、设备令牌或 API Key。
- 历史文档中的 `DSH` / `DSHM` / `DSH Mobile` 分别指上游引擎、早期产品名或早期构建名；当前产品名为 **MAKERY**。
- 版本引用统一写 `app / build / gateway / runtime` 四元组。
- 安全状态以 `security/agent-audit-20261130/STATUS.md` 与根目录 `SECURITY.md` 为准。
- 设计字体为 SIL OFL 1.1；分发时保留 `design/assets/licenses/` 与 `NOTICE.md`。
