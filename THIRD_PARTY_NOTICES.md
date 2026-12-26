# Third-Party Notices

MAKERY 的源代码采用 MITNC-1.1（MIT + No Capture License，见 `LICENSE`）。仓库和构建产物中包含或依赖的第三方组件保留各自许可证；本文件只做索引，不替代上游许可证文本。

| 组件 | 用途 | 许可证 / 说明 |
|---|---|---|
| DeepSeek Harness (DSH) `0.2.2-rc.1` / `@deepseek-ai/*` | 内核、Agent loop、工具、Web UI | 上游许可证；本仓库不重分发其完整运行时，构建时从 DSH 运行时获取 |
| Flutter / Dart | UI 框架 | BSD-3-Clause；见 Flutter SDK |
| Allo（`joshpuckett/allo`） | 英文字标/UI 字体 | SIL OFL 1.1；`app/assets/fonts/` 与 `research/design/assets/` |
| 寒蝉全圆体 ChillRoundF v3.0 | 中文回退字体 | SIL OFL 1.1；见 `research/design/assets/licenses/ChillRoundF-OFL.txt` |
| Noto Sans SC | 设计样张回退字体 | SIL OFL 1.1；`research/design/assets/` |
| KaTeX / `smart_latex` | 数学公式渲染 | KaTeX: MIT；字体: OFL/MIT；依赖版本见 `app/pubspec.yaml` |
| CodeGraph 1.6.3 | 代码图谱 | 见 `tools/codegraph-LICENSE.txt` |
| llama.cpp | 本地 GGUF 推理（已暂停） | MIT；`packages/dsh_model_runtime/` |
| Node.js / Termux 工具链 | 运行时 | 各自上游许可证；二进制不入库 |
| npm 依赖（gateway） | 网关 | 见 `plugin/pnpm-lock.yaml` 与各包 LICENSE |
| Dart/Flutter 依赖 | App | 见 `app/pubspec.lock` 与各包 LICENSE |

> 本文件不构成法律意见。公开分发前请按实际打包内容逐项核对上游许可证与 NOTICE 要求，尤其是 DSH 运行时、LibreOffice WASM、sharp WASM、字体与 CodeGraph。
