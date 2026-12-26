# MAKERY

MAKERY 是一个 Android 单 APK 应用：Flutter 客户端通过本机回环连接内置的 DSH Host（DSH `0.2.2-rc.1` / Node 24），默认只在本机 `127.0.0.1` 上运行，不依赖电脑。

仓库包含应用源码（Flutter / Kotlin / TypeScript 网关）、`dsm/1` 协议、构建工具与工程文档；应用支持插件、技能、模型服务、代码图谱与学习模式。

> 当前源码基线：App `1.8.0` / build `2026120108` / gateway `0.1.54` / runtime `dsh-0.2.2-rc.1-android-96`。
> 这不是 DeepSeek / DSH 官方仓库；这是个人/小范围项目，基于 DSH 内核做移动端改造。
> 工程文档、技术专题、安全审计与设计资料在 [`research/`](research/)。

## 核心能力

- **单 APK 本地运行时**：DSH `0.2.2-rc.1` 内核、Node 24、bash/git/rg/Python/pnpm、PTY、sharp/LibreOffice WASM 都在手机上运行。
- **DSH 原生插件**：Cordis 插件体系，插件中心支持索引、安装/更新/卸载、bundle/plugin 开关、Agent 预设和 Web 设置页。
- **本机 GUI**：Flutter 实现会话、聊天、工作区、文件、终端、模型服务、权限、用量、学习模式。
- **模型服务**：50+ 预设供应商/中转站 + 自定义 OpenAI/Anthropic 兼容端点；Key 分槽、自动探测、Vision 默认开启；1.7.1 起 Key 用 Android Keystore 加密。
- **原生插件中心**：内核组件 / 手机连接组件 / 已安装插件 / 官方可选组件分组；gateway 受保护，默认只允许 registry 索引来源。
- **技能管理**：浏览、新建、编辑 `SKILL.md`、导入/导出 zip、启停、删除；随包播种 `docx-report`、`git-workflow`、`android-log-triage`。
- **代码图谱（实验）**：本地 MCP server 提供 `codegraph_explore`，按工作区查符号/调用关系/影响范围；默认关闭。
- **学习模式**：可叠加在任意 Agent 预设上的 per-session mode；`study_report` / `study_ask` / `study_judge` + 课程 rubric + 原生卡片。
- **会话编排**：20 个低频工具延迟加载 + 7 个 `session_*` 工具；模型可跨会话创建/等待/读取子会话。
- **稳定性/安全**：宿主接管、退出码 75 自愈、强制 follow、attempt cache、WS 背压、长消息分段、KaTeX；非完全访问模式 Android shell fail-closed。
- **本地模型**：**2026-11-28 起暂时移出构建**；`packages/dsh_model_runtime` 源码保留，但 1.8.0 不启动 18321 端点、不注册 `dsh-local`/本地纯聊天 preset。

## 仓库结构

```text
makery/
  app/                 Flutter App + Android Kotlin 宿主
  plugin/              @local/dsh-mobile-gateway（TypeScript）
  packages/
    dsh_model_runtime/ 本地模型模块（已暂停，保留源码）
  protocol/            dsm/1 协议
  tools/               构建、E2E、P0/P1/P2 补丁与验证
  docs/                安装、运行时、验收、故障排查
  research/            工程文档（概览/技术专题/审计/设计）
  version.json         唯一版本源
  CHANGELOG.md         逐版本构建记录
  PROJECT-STATE.md     交接状态
```

## 构建

### 环境

- Flutter 3.47.9 / Dart 3.13.7
- JDK 17
- Android SDK 36 / Build Tools 36.1.0
- Node 24（网关与 DSH 运行时）
- Gradle 9.4.1 / AGP 9.2.1 / Kotlin 2.3.0

### 重要：仓库不含大二进制

为了控制仓库体积和避免敏感数据，以下内容**不在 Git 中**：

```text
app/android/app/src/main/assets/dsh-runtime.zip   (~136 MB)
app/android/app/src/main/assets/codegraph.zip     (~15 MB)
app/android/app/src/main/assets/abi/*.zip          (~110 MB)
app/android/app/src/main/jniLibs/**/*.so           (~210 MB)
packages/dsh_model_runtime/android/src/main/jniLibs/libdsh_llama.so
dist/                                               (APK/源码包/清单)
```

构建前需要从 Release 资产或作者本地 `dist/` 补齐这些文件。各目录下保留了 `README.md` 说明。

### 步骤

```bash
python tools/version.py check

cd app
flutter pub get
flutter analyze
flutter test
cd ..

# 标准版（需要先把目标 ABI 的 assets/abi 与 jniLibs 放回对应目录）
python tools/build_standard.py --target-platform android-arm64
# 模拟器
python tools/build_standard.py --target-platform android-x64
```

网关单独构建/测试：

```bash
cd plugin
npm install
npm test
npm run pack:tgz
```

运行架构：

```text
Flutter App
  ├─ dsm/1 WSS → wss://127.0.0.1:9450/mobile
  ├─ RuntimeChannel
  └─ 本机设备令牌
        ▼
DshRuntimeService
  └─ libnode.so → DSH Host 0.2.2-rc.1
       ├─ @local/dsh-mobile-gateway 0.1.54
       ├─ dsh-web-app 127.0.0.1:3080
       └─ 平台 shim
```

## 文档

- [项目介绍](research/project-introduction.md)
- [1.3.0 → 1.8.0 更新摘要](research/release-notes-1.3.0-1.8.0.md)
- [工程文档索引](research/topic-index.md)
- [安全审计（2026-11-30）](research/security/agent-audit-20261130/report.md)
- [后台冻结调研](research/case-studies/android-local-agent-freeze.md)
- 工程状态：[`PROJECT-STATE.md`](PROJECT-STATE.md)
- 逐版本改动：[`CHANGELOG.md`](CHANGELOG.md)
- 1.0–1.3.1 版本索引：[`docs/VERSION-HISTORY.md`](docs/VERSION-HISTORY.md)

## 社区讨论

- [Help wanted：Android 后台冻结下的 Host 存活与 turn 恢复设计建议](https://github.com/hbgdjb/makery/issues/1)

## 安全与边界

- 1.7.1 起，Android 非完全访问模式对 bash **fail-closed**；模型 Key 用 Keystore 加密，Agent 读取路径有 denylist；`web_fetch` 需审批且查询串脱敏。
- 但仍不是 OS 级沙箱；审计 P1/P2（运行期总预算、子会话权限继承、独立 runtime 进程/turn 续跑、插件隔离）尚未完成。详见 [`SECURITY.md`](SECURITY.md)。
- 特别版内置 Key 可被提取，**不要公开分发**；远程模式当前关闭。
- arm64 真机（vivo）仍未系统验收；绝大多数验证在 x64 `zcode_test`（API 35）完成。

## 许可

- 本仓库代码采用 MITNC-1.1（MIT + No Capture License）；见 [`LICENSE`](LICENSE)。
- DSH 上游、Flutter、Allo/寒蝉字体、KaTeX、CodeGraph、llama.cpp 等第三方组件保留各自许可证；见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
- `research/design/` 下的字体为 SIL OFL 1.1，许可见同目录 `assets/licenses/`。

## 致谢

MAKERY 建立在 DeepSeek Harness（DSH）内核、Flutter、以及大量开源组件之上。它不是官方产品，也不代表上游立场。
