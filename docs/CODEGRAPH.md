# 代码图谱（CodeGraph）实验功能

DSH Mobile 1.3.0 起可选启用本地代码图谱。它把 CodeGraph 1.6.3 的 JS/WASM
负载裁剪后放进 APK，复用 App 自带 Node 24.22.2 与 Termux SQLite（FTS5），
不运行官方 Linux 包里的 glibc Node，也不加载平台原生 kernel。

![代码图谱设置](screenshots/codegraph-settings.png)

![Agent 调用代码图谱](screenshots/codegraph-tool.png)

## 开关与数据

- **默认关闭**，设置 → 核心 → 代码图谱。
- 打开总开关后需要重启本机 DSH；App 会询问并自动重启。
- 关闭会删除 `codegraph-mcp.yml` 并重启 DSH，MCP 进程和 Agent 工具消失。
- 关闭**不删除**工作区里的 `.codegraph/`；删除索引是单独操作。
- 组件缓存约 135 MB（解压后），关闭后可在代码图谱页删除；下次启用会重新解压。

## 工作方式

```text
Flutter 代码图谱页
  ├─ RuntimeChannel：开关、组件信息、删除组件缓存
  └─ gateway：codegraph.status/init/sync/rebuild/cancel/delete
        ├─ 一次性 CLI：libnode.so → codegraph.js init/sync/index
        └─ DSH Host
             └─ @deepseek-ai/dsh-mcp-client (serverName: codegraph)
                  └─ libnode.so → codegraph.js serve --mcp
                       └─ workspace/.codegraph/codegraph.db
```

MCP server 的 `cwd` 是一个空的 `files/dsh/codegraph-home`，因此没有默认项目；
工具 schema 要求 Agent 传 `projectPath`，同一进程可服务多个工作区。

网关生成的 overlay 在 `files/dsh/codegraph-mcp.yml`，关键环境：

- `CODEGRAPH_TELEMETRY=0`、`CODEGRAPH_NO_UPDATE_CHECK=1`、`DO_NOT_TRACK=1`
- `CODEGRAPH_KERNEL=0`（不加载 Linux `.node`）
- `CODEGRAPH_NO_DAEMON=1`（不启动后台 daemon）
- `CODEGRAPH_QUERY_POOL_SIZE=0`、`CODEGRAPH_PARSE_WORKERS=2`
- `CODEGRAPH_PARSE_TIMEOUT_MS=30000`

## 使用流程

1. 设置 → 核心 → 代码图谱，启用并重启。
2. 打开某个工作区的代码图谱条目，选择「建立索引」。
3. 索引完成后，Agent 在会话里会看到 `mcp__codegraph__codegraph_explore`。
4. 文件改动后 MCP server 的文件监听会增量同步；如果监听不可用，可用「立即同步」。
5. 关闭功能后索引保留，可在同一页删除。

## Agent 策略

启用时会在 `$DSH_HOME/AGENTS.md` 写入带标记的说明：

- 先调用 `mcp__codegraph__codegraph_explore`，`projectPath` 传当前工作区绝对路径。
- 动态分发（eval、反射、注入、字符串拼装方法名）和框架约定入口要回读源码或 grep。
- 爆炸半径是下界；高风险改动前回读源码。
- 看到 ⚠️ 陈旧横幅时直接 Read 被点名的文件。
- 未建立索引的工作区用内置工具，不要自行初始化。

## 包与版本

构建前准备裁剪资产：

```bash
python tools/build_codegraph_asset.py \
  --tarball /path/to/codegraph-linux-x64-1.6.3.tgz
# 或 --lib /path/to/package/lib
```

脚本只打包 `lib/dist`、`lib/node_modules`、`lib/package.json`，拒绝
`lib/kernel`；输出 `app/android/app/src/main/assets/codegraph.zip`（约 15 MB）。
版本固定为 1.6.3；升级时同步修改 `CODEGRAPH_VERSION`、运行时标记并重建索引。

## 已知限制

- 官方不支持 Android；这里依赖 Node 24 + JS/WASM 路径，属于二次集成。
- 索引位置在 `workspace/.codegraph`，共享存储（FUSE）比内部存储慢。
- 大项目索引可能耗时数分钟并占用数百 MB；默认不自动索引。
- MCP 子进程以 App UID 运行，不受 DSH workspace-write 沙箱约束；`projectPath`
  由网关校验到 App 文件目录或共享存储子目录。
- 关闭时单工作区是软关闭；全局开关才是硬关闭。
