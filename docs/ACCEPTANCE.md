# 验收清单

M1 + M2 的可重复验收流程。每项给出命令/操作与判定标准；全部勾选即可交付。

> 环境准备与构建注意事项见 [`INSTALL.md`](INSTALL.md)；失败时先查 [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md)。

## 0. 前置条件

- [ ] 工程位于 ASCII 路径 `G:\dsh-harness-mobile-work`（中文路径会让 Flutter analyzer 崩）。
- [ ] `JAVA_HOME`、`ANDROID_HOME`、`GRADLE_USER_HOME`、Flutter 镜像变量已按 INSTALL.md 第 1 节导出。
- [ ] `mobiletest` profile 已装插件并重启；`netstat -ano | findstr ":9450"` 有 `LISTENING`。
- [ ] 手机/模拟器与电脑同一私网；模拟器用 `10.0.2.2:9450`，真机用 `ipconfig` 的 LAN IPv4。
- [ ] 组网验收时：电脑与手机已登录同一 Tailscale 账号，手机 Tailscale 为 Connected；或已接好 WireGuard。
- [ ] 面板可打开：`http://127.0.0.1:3082/dsh-mobile/`。

## 1. 自动化门槛（必须全绿）

在 `G:\dsh-harness-mobile-work` 下执行：

```powershell
# 插件：构建 + 单测（当前 16 个用例）
cd plugin
& 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe' `
  'G:\DSH\resources\runtime\primary-runtime\dependencies\pnpm\bin\pnpm.cjs' test

# 插件类型检查
& 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe' `
  'G:\DSH\resources\runtime\primary-runtime\dependencies\pnpm\bin\pnpm.cjs' run typecheck
```

- [ ] `# pass 16` / `# fail 0`；typecheck 无输出。
- [ ] `package.json` 的 test 脚本保持 `node --test`（不要改回 glob/目录形式）。

```powershell
# 后端 e2e（需要 mobiletest 正在运行）
cd ..
node tools/e2e-pair.mjs
node tools/e2e-session.mjs --create --text "只回复两个字：在线"
node tools/e2e-m2.mjs
node tools/e2e-terminal.mjs
node tools/e2e-approval-notify.mjs
```

- [ ] `e2e-pair` 完成 hello/pair/auth/resume，写出 `tools/.device.json`。
- [ ] `e2e-session` 打印 `prompt accepted: true` 且 `assistant: 在线`（实时事件，非仅历史）。
- [ ] `e2e-m2` 覆盖 file.list/read/download/upload 与 terminal.create/follow/command/resize/close。
- [ ] `e2e-terminal` 白名单命令执行成功。
- [ ] `e2e-approval-notify` 收到 `approval.request` + `notify`，拒绝后 Agent 收到 `rejected`。

```powershell
# Flutter
cd app
flutter analyze
flutter test
flutter build apk --debug
```

- [ ] `flutter analyze` 0 issues。
- [ ] `flutter test` 7/7。
- [ ] 生成 `build\app\outputs\flutter-apk\app-debug.apk`。

## 2. M1 验收（对应计划七条）

| # | 验收项 | 操作 | 判定 |
|---|---|---|---|
| 1 | 局域网发现 | App 扫描页等待 mDNS；再用手填 IP/二维码 | 至少一种方式能连上；mDNS 失效不阻塞 |
| 2 | 配对与免配对重连 | 扫码或输 6 位码；重启 DSH / 杀 App 再开 | 首次配对成功；重启后自动认证，不再要码 |
| 3 | 真实会话列表与历史 | 首页点「全部会话」，进入任一历史会话 | 标题/时间/运行状态/模型正确；历史消息与电脑端一致 |
| 4 | 下发任务与流式输出 | 在会话页发一句话 | 助手文本增量滚动；工具卡片出现；状态从 running → idle |
| 5 | 手机审批 | 电脑端触发一次 `write` 审批 | 手机弹审批条；拒绝后 Agent 收到 `rejected` 并停止 |
| 6 | 断线重连与前台服务 | 关 Wi-Fi 10 秒再开；按 Home | 自动重连；会话状态恢复；通知栏常驻「已连接 …」 |
| 7 | 仅私网监听 | `sys.hello` 正常；用公网地址/非私网来源连接 | 私网可连；公网来源被拒绝；无中继/云端依赖 |

- [ ] 七项全部通过。第 5 项如只验证拒绝路径，请在备注写明。

## 3. M2 验收

| # | 验收项 | 操作 | 判定 |
|---|---|---|---|
| 1 | 工作区浏览 | 会话页 → 右上角「…」→「工作区文件」 | 能列目录、进子目录、返回 |
| 2 | 文本预览 | 打开一个文本文件 | 内容正确；大文件分页加载 |
| 3 | 下载到手机 | 下载一个二进制/文本文件 | 大小与电脑端一致；可再次打开 |
| 4 | 上传并交给 Agent | 「+」选文件 → 发送 prompt | 附件 chip 显示大小；Agent 读到内容并回复 |
| 5 | 终端创建/执行 | 会话页 → 右上角「…」→「远程终端」→ `pwd` | 弹出二次确认；执行后输出真实 cwd；无常驻垃圾字符 |
| 6 | 终端重连恢复 | 终端页断开重连 | 收到 screen snapshot，历史输出恢复 |
| 7 | 通知 | 完成一次任务；再触发一次审批 | 通知栏出现任务完成与待审批通知 |
| 8 | 多端审批同步 | 两台设备同时在线，一台处理审批 | 另一台的审批条经 `approval.resolved` 自动收起 |

- [ ] 八项全部通过。

## 4. 网络扩展验收（校园网 / 组网）

详见 [`REMOTE_ACCESS.md`](REMOTE_ACCESS.md)。至少准备一个「LAN 可达」和一个「LAN 不可达、组网可达」的场景。

| # | 验收项 | 操作 | 判定 |
|---|---|---|---|
| 1 | 多地址广告 | 电脑开 Tailscale，打开面板 | 「连接地址」同时列出 LAN 与 `100.x`（有 ULA 也应列出） |
| 2 | QR 携带备用地址 | 点 LAN 地址生成二维码；用 App 扫 | 配对成功后设置页「连接地址」有 LAN + `100.x` 两条 |
| 3 | 自动回退 | 手机从 Wi-Fi 切到移动数据（或关 Wi-Fi） | 数秒内从 LAN 切到 `100.x` 并恢复连接 |
| 4 | 记住可用地址 | 回退成功后杀掉 App 再开 | 直接走 `100.x`，不再先等 LAN 超时 |
| 5 | DERP / direct | 切换网络前后执行 `tailscale ping 100.x` | 两种路径至少各记录一次；都能连上 |
| 6 | 公网拒绝 | 从非白名单来源连接 9450（或把公网 IP 加进测试） | 握手前断开；日志出现「拒绝非白名单来源」 |
| 7 | 旧数据迁移 | 安装旧版 APK 配对一次，覆盖安装新版 | 不清数据也能连接；`hosts` 自动补成单地址 |
| 8 | 地址管理 | 设置页移除一条失效地址 | 列表更新；剩最后一条时不可移除 |

- [ ] 八项全部通过（第 6 项可在路由器/另一网段发起，不要真的暴露公网）。
- [ ] 插件单测覆盖：`100.64.0.0/10` 允许、`100.63/100.128` 拒绝、IPv6 ULA、QR `alt`、配置校验。

## 4A. 本地运行时验收（2026-11-14，模拟器）

| # | 验收项 | 操作 | 判定 |
|---|---|---|---|
| 1 | 首次解压 + 依赖安装 | 全新安装后进入本机模式 | 日志出现 `pnpm install exit=0 gateway=true`、`plugin profile provisioned` |
| 2 | 自动配对 | 等待 Host 启动 | App 状态变「已连接」，设备名「本机 DSH」 |
| 3 | 工具链 | `adb shell` 内执行 node/bash/git/rg/python/pnpm | 版本分别为 24.22.2 / 5.3 / 2.56 / 15.2 / 3.14 / 11.28 |
| 4 | Node 能力 | `node:sqlite`、`node-pty`、sharp WASM | 三者均返回成功 |
| 5 | 模型链路 | 临时把 profile 指向 mock OpenAI，发 prompt | 收到流式 `ONLINE`，随后恢复真实 baseURL |
| 5A | 真实模型 | 在模拟器写入有效 Open Design Key，发长任务 | 真实模型流式回复；最终消息完整；自动滚动到底；无 401/MISSING_CREDENTIAL |
| 6 | DSH Web UI | 设置 →「DSH 设置 / 插件」 | 应用内 WebView 打开，无 401；Preview Notice → 首页 |
| 7 | 插件市场 | WebView 侧栏 → Plugins | 显示 Built-in plugin settings / Experimental plugins / Custom plugin indexes |
| 8 | 保活 | 设置 →「后台保活」→ 允许 | `dumpsys power` 有 `dsh-mobile:runtime`；`deviceidle whitelist` 有本包 |
| 9 | 覆盖升级 | 递增 `RUNTIME_VERSION` 后覆盖安装 | 重新解压、重新 provision，本机连接恢复 |
| 10 | 流式平滑 | 真机发 400 词长任务 | `dumpsys gfxinfo` 0 janky、50th 5ms；文本连续显现、自动滚动跟手；用户确认 |
| 11 | 工具行紧凑 | 触发多个 bash/搜索工具 | 每个工具只占一行：图标 + 名称 + 参数摘要 + 耗时；点按可展开 |
| 12 | 状态胶囊 | 观察等待/思考/工具/生成阶段 | 黑白三柱动效 + 状态文字 + 计时；无蓝色 |
| 13 | 思考链 | 触发 reasoning 输出 | 限高显示最新内容并自动跟随，不再只显示开头几行 |
| 14 | 首页字标 | 打开首页，鼠标悬停/手指拖动 | 大号 `DSHM` 粒子字完整显示；指针附近粒子向外旋开、移开回弹；黑白 |
| 15 | 工作区自动分配 | 设置 → 工作区 → 新建工作区（名称 + 存储位置）；首页 + 新建会话 | 目录自动创建；会话选择器可切换/新建；新会话 cwd 为所选工作区 |
| 16 | 官方实验 Bundle | 打开 DSH WebView → Plugins | 出现 Discover 标签；Agent teams 为开启状态；无 bundle 加载错误 |
| 17 | 模型选择 | 会话菜单 → 模型与推理强度 → 选 Medium → 应用 | 会话 modelSelection 为 `local / deepseek-v4.1-flash / medium`；标题显示模型名 |
| 18 | 语音输入 | 输入框 mic 按钮 | 调起系统语音识别；识别结果写入输入框 |
| 19 | 会话状态/用量 | 会话菜单 → 会话状态 / 用量 | 显示模型、上下文、运行统计、Plan/预设；有 Token/Goal/子 Agent/任务时显示对应卡片 |
| 20 | 仅本机模式 | 冷启动 | 不加载远程设备；有本机令牌时自动启动并进入首页；设置无远程连接/地址/指纹 |
| 21 | 原生插件设置 | 设置 → 插件与实验功能 | 直接列出 bundle/插件并由开关启用停用；无需进入 DSH WebView |
| 22 | 一行式思考 | 发一个带 reasoning 的 prompt | 运行时只显示最新一行；完成后显示「已完成思考」一行，点开看全文 |
| 23 | 执行过程大栏 | 发一个触发 bash 的 prompt | 运行中一个「执行过程」面板展开；正文开始后自动收起为一行 |
| 24 | 异常恢复 | 构造/遇到 MALFORMED_RESPONSE 或 turn error | 显示错误条和「继续」；发送纠正提示后恢复执行 |
| 25 | 附件上传 | 输入框 + → 选择 Downloads 中的文本文件 → 发送“文件里是什么” | 显示附件 chip；上传成功；工具读取文件；回答内容正确 |
| 26 | 权限模式 | 点输入框上方权限胶囊，依次切换计划/确认/自主/完全访问 | 胶囊文案与勾选同步；计划模式可开启；不出现 UNKNOWN_METHOD/UPSTREAM |
| 27 | 上下文用量卡 | 完成一轮真实模型回复后点右侧百分比 | 显示上下文容量、消息/工具/系统提示词占比、缓存命中率与会话 Token |
| 28 | 新会话选工作区 | 首页 + → 选择工作区或现场新建（名称 + 存储位置） | 工作区列表正确；目录自动分配；会话 cwd 为所选目录 |
| 29 | 思考过程保留 | 发一个触发多次工具调用并产生 reasoning 的任务，展开执行过程 | 工具前/后的思考各自保留，按顺序与工具行交错显示 |
| 30 | Agent 预设 | 新会话首轮前点输入框上方预设胶囊，切换标准/PTC/极简/Cordis；首轮后再打开 | 四套预设可选并写回；首轮后锁定并提示新建会话 |
| 31 | read_image | 让 Agent 对 Downloads 中的 PNG 调用 read_image | 不再 EACCES；返回图片描述 |
| 32 | 执行过程自动滚动 | 让 Agent 连续执行多个带 sleep 的命令，运行中观察列表 | 新增工具/思考行持续贴底；面板最后一行不被状态胶囊遮挡 |
| 33 | 畸形工具 JSON 恢复 | 构造/遇到 MALFORMED_RESPONSE | Agent 在同一 step 内收到纠正并重试；不执行畸形调用；最多重试 2 次后才报错（已用强制触发验证） |
| 34 | workflow | 让 Agent 用 workflow 跑一个简单程序 | worker 能启动并返回结果，不再缺 libz.so.1 |
| 35 | zstd 执行权限 | `zstd --version` | 可直接执行，不再 Permission denied |
| 36 | 执行过程贴底 | 连续多工具长任务，观察输入框上方三枚胶囊出现后的列表 | 过程面板最后一行始终在状态胶囊上方，不被截断 |
| 37 | live 思考位置 | 执行过程中观察过程面板 | 「正在思考…」在已完成思考和工具行之后，位于面板最下方 |
| 38 | 后台断线恢复 | 执行中切后台，模拟/等待连接断开再回前台 | 断线显示重连横幅；45 秒失败后停止等待并显示「重新连接」；回前台立即重连 |
| 39 | 计时器持久化 | 执行中退回首页再进入运行中的会话；执行中追加引导 | 计时从 turn 起点继续，不重置；追加引导也不重置 |
| 40 | 中途引导投递（steer） | 长任务执行中保持“插话”，发送“只改 X，不要动 Y” | 网关以 steer 投递；当前 turn 不中断，在下一步采用该要求；最终输出体现 |
| 40A | 排队投递（queue） | 执行中切换到“排队”发送 | 当前轮输出不变；当前轮结束后新 turn 处理；待处理区显示“已排队” |
| 40B | 待处理引导显示 | 执行中发送引导，观察待处理区/状态栏/过程面板；其间断线重连 | 待处理项从“发送中”变为“已插入/已排队”；不切断过程面板；不退回“正在连接模型服务”；重连后仍在；服务端确认后移入对话 |
| 40C | 重复文本与顺序 | 连续发送两条相同文本的引导 | 两条独立待处理项，按 requestId 逐一确认；不重复、不消失、不错位 |
| 40D | steer 不可用回退 | 模拟上游拒绝 steer | 网关回退 queue；待处理项提示“已改为排队”，不假装成功 |
| 40E | Host 上下文过滤 | 正常发消息；再切换模型后发一条 | 聊天记录只出现用户气泡和模型回复，不出现 `Time sampled…`、`[model changed…]` 等灰底上下文 |
| 40F | 版本号 | 抽屉底部；设置 → 关于；对比 APK 文件名 | 显示 `1.1.0 (2026111801)`、edition/ABI、网关、运行时、DSH 版本；与 `dist/manifest.json` 和 APK versionName/versionCode 一致 |
| 41 | 后台冻结提示 | 执行中切后台 20 秒以上再返回 | 显示冻结提示与「停止本轮/继续等待」 |
| 42 | 后台设置入口 | 设置 → 电池优化 / 后台耗电管理 / 自启动 / 开发者选项 | 分别打开系统对应页面，返回后有操作提示；找不到厂商页时回退到应用信息 |
| 43 | 模型服务预设与探测 | 设置 → 模型服务 → 选择预设/自定义，填 Base URL 和 Key → 自动探测模型 | 列出端点模型；选择默认模型；HTTP 端点提示明文风险 |
| 44 | 自定义模型保存 | 保存配置 | `models.configure` 动态应用，Host 不重启；新会话使用新默认模型；恢复默认可还原 |
| 45 | 快速切换模型 | 聊天页点击标题下方模型名 | 列出全部模型并切换当前会话，无重启 |
| 46 | 提问工具 | 让 Agent 调用 ask_user_question，单/多选并提交 | 原生问题卡出现；提交后工具收到答案；取消/跳过可用 |
| 47 | 网页搜索 | 配置 DeepSeek 搜索 Key 后让 Agent 搜索 | web_search 正常返回来源，不再缺凭据 |
| 48 | 推理强度兼容 | 切换模型后继续使用旧会话/旧默认 effort | 不再报 “does not support reasoning effort”；模型可正常请求 |
| 49 | 存储位置枚举 | 设置 → 工作区 → 新建工作区 | 列出已挂载应用专属卷；无 SD 卡时只有「设备存储」；显示可用空间 |
| 50 | SD 卡工作区 | 插入 SD 卡 → 新建工作区 → 选 SD 卡 | 目录位于 `/storage/<UUID>/Android/data/<pkg>/files/workspace/<name>`；记录写入 volumeId |
| 51 | 卷标签显示 | 工作区列表 / 新会话选择器 | 显示「设备存储/…」「SD 卡/…」，不再出现硬编码 `/files/workspace` |
| 52 | 同名不同卷 | 设备存储和 SD 卡各建「测试」 | 两个工作区共存并用卷标签区分；同卷再建「测试」自动变为「测试-2」 |
| 53 | 拔卡处理 | 创建 SD 工作区后卸载 SD → 刷新或重进页面 | 显示「存储未挂载」；点击不切换；新建会话被阻止并提示，不静默回退 |
| 54 | 重新插卡 | 重新挂载 SD → 点刷新 | 工作区恢复可用；原路径和 cwd 可继续使用 |
| 55 | 旧记录兼容 | 用旧版本数据启动新版本 | 记录不丢；无 volumeId 记录按路径匹配，匹配不到显示完整路径；路径不存在时不可用 |
| 56 | 权限边界 | 全程操作 | 不新增存储权限弹窗；不使用 All files / SAF / `content://` |
| 57 | Host 外部 cwd | SD 工作区新建会话，让 Agent 读写文件并执行终端命令 | Host 接受外部 cwd；工作区文件页可见；若拒绝则记录 BLOCKED 与 `host.log` |
| 58 | 设置首页 2.0 | 打开设置 | 顶部显示运行时状态卡（状态/版本/地址/重启/日志）；分组为核心/系统/诊断/本地模型/外观；根级没有「DSH 高级设置（Web）」 |
| 59 | 插件中心-分组 | 设置 → 插件中心 | 分为内核组件 / 手机连接组件 / 已安装插件 / 官方可选组件 / 其他；内核条目折叠只读；gateway 明确标注受保护 |
| 60 | 插件中心-详情 | 点任一 bundle | 显示类型、来源、包名、版本、安装 spec、可卸载、只读原因、说明、包含插件；可在 DSH Web 中打开 |
| 61 | 插件中心-启停 | 切换可管理的 bundle/插件条目 | 停用前二次确认；成功后刷新列表；失败显示友好错误并保持原状态；受保护/内核条目不可切换 |
| 62 | 插件中心-发现/索引 | 切到「发现」「索引」 | 可浏览已配置索引、搜索、安装/更新；可添加/删除/刷新索引；无索引时显示添加入口；先看索引再切发现不空白 |
| 63 | 插件 API 探测 | 查看 `docs/PLUGIN_API_PROBE.md` | 记录 pluginManager/pluginMarket 能力、路线 A 结论、0.1.28 保护/安装策略 |
| 64 | 原生安装插件 | 添加索引 → 发现 → 安装 | 全屏进度页显示步骤；安装前校验 expectedName/expectedVersion；成功后已安装列表出现插件 |
| 65 | 安装后重启 | 安装返回 `restart-required` 时点「立即重启」 | Host 重启，App 重新连接成功后才提示完成；失败给出错误 |
| 66 | 取消安装 | 安装进度页点取消 | 状态变为已取消或提示已进入应用阶段；profile 恢复 |
| 67 | 原生卸载 | 插件详情 → 卸载插件 | 输入包名确认；完成后列表消失，profile 依赖和 bundle 选择移除 |
| 68 | 原生更新 | 已安装插件的详情 → 检查更新 → 更新 | 版本变化；失败时 Host 恢复旧 profile；受保护/必需 bundle 不提供更新 |
| 69 | 索引管理 | 索引页添加/删除/刷新 | 添加 HTTPS 索引后可搜索；最多 10 个；删除不卸载插件；失败保留旧缓存并显示错误 |
| 70 | 插件详情 README | 打开已安装或市场条目详情 | 显示 README/详情 Markdown；无文档时显示空态；超长内容截断 |
| 71 | 本机 owner | 本机设备连接 `sys.hello`/`pair` | 回环设备为 owner，可执行安装/卸载/切换；LAN 设备仍用默认 tier |
| 72 | 回环安全 | 非回环连接尝试插件管理 | 未达到 owner 时返回 FORBIDDEN，不修改 profile |
| 73 | gateway 保护 | 在插件条目/详情/DSH Web 尝试停用或卸载 `@local/dsh-mobile-gateway` | 返回 `management-required`；9450 不断开；bundle 显示不可卸载 |
| 74 | 内核条目只读 | 展开「内核与受保护条目」 | 不显示开关；只能通过 Bundle 开关管理可选功能 |
| 75 | 安装来源策略 | 关闭高级来源时输入本地路径/file:/git/tarball | 网关返回 `INSTALL_SOURCE_NOT_ALLOWED`；开启高级来源并确认后才允许 |
| 76 | 失败不误报 | 模拟 `application=failed` 或 `management-required` | App 显示失败/受保护，不显示“已启用/已停用” |
| 77 | 操作恢复 | 安装中离开进度页，再进插件中心；或重启 Host | 显示上次操作横幅；运行中可回到进度；重启后显示 `OPERATION_INTERRUPTED` 而非永久转圈 |
| 78 | 载荷裁剪 | 抓取 `plugins.list` 响应 | 默认不含 base64 图标；`includeEntries/includeRows/includeIcons` 生效 |

- [x] 第 1–32、36、37、39、40 项在 `zcode_test` 验证；第 38/41 项代码已接入，需真机后台场景复验；第 33 项已用强制 MALFORMED_RESPONSE 验证；第 34/35 项随本版运行时修复。附件、权限、用量卡、工作区自动分配、思考保留、Agent 预设、read_image 与自动滚动为 2026-11-15 新增。
- [ ] A 路线多卷工作区（第 49–57 项）代码与自动化测试已接入；无 SD 卡时仅能验证设备存储路径，SD 创建、拔插卡与 Host 外部 cwd 需真机复验。
- [ ] 插件中心（第 58–78 项）代码与自动化测试已接入；没有连接设备，设置页布局、真实列表、保护/分组和操作恢复需真机/模拟器复验。
- [x] P2 插件生命周期在 Windows + 本机 profile 验证：本地测试 bundle 安装/卸载成功，pnpm 退出码 0，阶段事件可见；format-1 本地索引 `indexes/setIndexes/catalog` 通过。
- [x] 插件保护在隔离 Host 验证：gateway 条目/ bundle 均为 `management-required`，`setPluginEnabled`/`setBundleEnabled` 被拒绝，`removable=false`。
- [ ] Android 真机、真实 HTTPS 索引、更新/取消/失败回滚仍未验证（第 64–72 项）。
- [ ] 长时间后台 / 重启后的保活复验仍可继续观察。

## 5. 安全与边界

- [ ] 证书指纹随二维码/面板展示；删除 `tls\server-cert.pem` 后旧设备必须重新配对。
- [ ] `device.revoke` 后该设备立即断开，重连报 `AUTH_FAILED`。
- [ ] 配对码 10 分钟过期、3 次错误锁定；错误码分别为 `PAIR_CODE_EXPIRED` / `PAIR_CODE_EXHAUSTED`。
- [ ] 文件路径 `..`、绝对路径、符号链接逃逸返回 `FORBIDDEN`（工作区 junction 属预期拒绝）。
- [ ] 终端命令含 `; & | < >` 或不在白名单时被拒绝。
- [ ] `audit.jsonl` 记录方法/设备/会话/结果/耗时；`terminal.command` 含命令原文；不含提示词正文。
- [ ] `tools/.device.json` 与 `devices.json` 中的令牌未被贴进文档/提交。
- [ ] 默认 `allowedCidrs` 含 `100.64.0.0/10`，且公网地址（如 `8.8.8.8`、`100.128.0.1`）被拒绝。
- [ ] `security.allowNonLan` 保持 `false`；除非明确需要，避免放行任意来源。

## 6. 交付物

- [ ] `plugin/` 可 `pnpm test` + `pnpm run typecheck`。
- [ ] `plugin/scripts/dev-install.ps1 -Profile <p>` 可一条命令重装。
- [ ] `app/build/app/outputs/flutter-apk/app-debug.apk` 可安装。
- [ ] `README.md`、`docs/INSTALL.md`、`docs/TROUBLESHOOTING.md`、`docs/ACCEPTANCE.md`、`docs/REMOTE_ACCESS.md`、`protocol/README.md` 与当前实现一致。

## 7. 验收记录

| 日期 | 执行人 | profile | 设备 | 结果 | 备注 |
|---|---|---|---|---|---|
| 2026-11-10 | ZCode | mobiletest | zcode_test 模拟器 | 通过 | M1 + M2；插件 8/8；sessionId 修复后实时事件复验通过 |
| 2026-11-11 | ZCode | mobiletest | zcode_test 模拟器 | 部分 | 网络策略自动化通过（插件 16/16、analyze 0、test 7/7）；模拟器验证「不可达主地址 → 可达备用地址」配对、冷启动重连、多地址列表与移除；真机 Tailscale 回退待复验 |
| 2026-11-14 | ZCode | local | zcode_test 模拟器 | 通过 | 本机运行时：解压/provision/自动配对/工具链/sqlite/pty/sharp/WebView 插件页/保活/电池白名单/mock prompt；真实 Open Design Key 长回复完整、自动滚动；arm64 包已构建，真机待复验 |
| 2026-11-14 | ZCode | local | vivo V2564A | 通过 | 网关 0.1.3 + typewriter 平滑；400 词真实长回复 0 janky、50th 5ms、录屏约 34fps；用户确认卡顿解决 |
| 2026-11-14 | ZCode | local | zcode_test 模拟器 | 通过 | 工具卡单行化、黑白状态胶囊、思考链最新内容显示；DSHM 粒子字标完整显示，指针旋涡/回弹验证；待装最终 arm64 包到 vivo |
| 2026-11-15 | ZCode | local | zcode_test 模拟器 | 通过 | 工作区选择到 `Download/dsh-test`，新会话 cwd 正确、文件页可见；8 个官方实验 bundle 合并挂载，WebView 出现 Discover，Agent teams 开启 |
| 2026-11-15 | ZCode | local | zcode_test 模拟器 | 通过 | 模型选择/Medium effort 写入会话 modelSelection；系统语音识别可调起；待装最终 arm64 包 |
| 2026-11-15 | ZCode | local | zcode_test 模拟器 | 通过 | 会话状态/用量读取 projections；显示模型/上下文/运行统计/Plan/Agent 预设；待装最终 arm64 包 |
| 2026-11-15 | ZCode | local | zcode_test 模拟器 | 通过 | 远程连接关闭：冷启动自动进入本机 DSH；设置隐藏远程配对/地址/指纹；待装最终 arm64 包 |
| 2026-11-15 | ZCode | local | zcode_test 模拟器 | 通过 | 原生插件页：`plugins.list` 成功列出 bundles/plugins，开关页可直接操作；待装最终 arm64 包 |
| 2026-11-15 | ZCode | local | vivo V2564A | 通过 | 一行式思考：运行时最新一行、完成后「已完成思考」；用户确认效果达到预期 |
| 2026-11-15 | ZCode | local | zcode_test 模拟器 | 通过 | 执行过程大栏：运行中展开，正文开始自动收起；错误条/继续已接入，待故障复现 |
| 2026-11-15 | ZCode | local | zcode_test 模拟器 | 通过 | 权限胶囊与四模式菜单已接入，计划/自主模式切换验证成功；附件上传修复并用 Agent 读取验证；上下文用量卡显示 1.2 万/100 万、分类占比与 92.4% 缓存命中率；工作区自动分配与新会话选择器验证 |
|  |  |  |  |  |  |
