# @local/dsh-mobile-gateway

DSH Host 插件：局域网 TLS/WSS、配对、设备令牌、mDNS、会话桥、审批桥、配对面板。

## 构建

```powershell
& 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe' `
  'G:\DSH\resources\runtime\primary-runtime\dependencies\pnpm\bin\pnpm.cjs' install
& 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe' `
  'node_modules\typescript\bin\tsc' -p tsconfig.json
```

## 安装到 DSH profile

```powershell
.\scripts\dev-install.ps1 -Profile mobiletest
```

脚本执行 `tsc` → `pnpm pack` → `dsh plugin add` → 把 bundle 写进 profile 的 `dsh.profile.bundles`。安装后重启对应 DSH profile。

## 结构与关键点

| 文件 | 作用 |
|---|---|
| `src/server.ts` | TLS/WSS 服务、LAN 过滤、限流、握手/续传、方法分发 |
| `src/pairing.ts` | 6 位一次性配对码、二维码 payload |
| `src/devices.ts` | 设备注册表，令牌只存 SHA-256 |
| `src/session-bridge.ts` | `sessionController` 适配、事件归一化、assistant 增量合并 |
| `src/approvals.ts` | `approval/request` 前置监听，手机优先、超时交桌面 |
| `src/panel.ts` | DSH webServer 同源面板 / 独立回环面板（QR、码、设备） |
| `src/discovery.ts` | `_dsh-mobile._tcp` mDNS |
| `src/tls.ts` | 自签证书生成与指纹 |
| `src/skills/` | `$DSH_HOME/skills` 技能管理：校验、原子落盘、启停、导入导出、内置技能播种 |
| `builtin-skills/` | 随网关播种的内置技能（`docx-report`、`git-workflow`、`android-log-triage`） |

## 测试

```powershell
& 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe' --test tests\*.test.mjs
```

审批链路排障：设置 `DSH_MOBILE_DEBUG=1` 后重启 profile，会写 `~/.dsh/mobile-gateway/approval-debug.log`。
