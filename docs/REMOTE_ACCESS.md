# 校园网 / 普通网络下的远程访问

目标：**不开放公网端口**，让手机在校园网、家庭网络、移动数据下都能连到电脑。局域网直连保持原样，组网（Tailscale / WireGuard）作为跨网段与穿透 NAT 的通道。

推荐默认组合：

- **Tailscale 优先**：电脑和手机加入同一 tailnet，手机走 `100.64.0.0/10` 地址直连或 DERP 中继。
- **WireGuard 兼容**：自建 WireGuard 的 `10.x` 地址已在默认白名单内，无需改代码。
- **出发前配对**：在同一个局域网里扫码，App 会同时保存 LAN 和组网地址。
- **多地址自动回退**：重连时先试上次成功的地址，失败后按顺序换下一个。

## 1. 支持的场景

| 场景 | 走哪条路 | 说明 |
|---|---|---|
| 电脑与手机同一 Wi-Fi / 有线同网段 | LAN 地址 | 最快；mDNS 可用时还能自动发现 |
| 校园网 Wi-Fi + 有线电脑，AP 隔离 | 3 秒内 LAN 失败 → Tailscale `100.x` | 这是本次要解决的主场景 |
| 手机移动数据 | Tailscale `100.x`（直连或 DERP 中继） | 不需要公网 IP |
| 家庭网络 | LAN 优先；不在家时 Tailscale | 与普通远控一致 |
| 自建 WireGuard | `10.x` 地址 | 默认白名单已包含 `10.0.0.0/8` |
| 公网 IPv4/IPv6 直连 | **默认拒绝** | 需要显式加 CIDR，风险自负 |

网关仍然监听 `0.0.0.0:9450`，但准入只放行白名单来源；公网来源在 TLS 握手前就被断开，不会看到证书或配对接口。

## 2. 一次性准备（Tailscale）

电脑：

1. 安装 Tailscale 并登录你的账号。
2. 确认拿到地址：

   ```powershell
   tailscale ip -4          # 100.x.y.z
   tailscale status         # 电脑与手机都应显示在线
   ```

3. 确认 Windows 防火墙放行 `DeepSeek Harness.exe` 的入站 TCP 9450。Tailscale 接口属于专用网络，通常沿用现有规则。

手机：

1. 安装 Tailscale（Play 商店或 APK），登录**同一账号**。
2. 打开开关，状态显示 Connected。
3. 在手机浏览器访问 `http://100.x.y.z:9450` 应能建立 TCP 连接（返回 TLS/HTTP 错误也算通，说明路由到了）。

> DERP 中继也能用，只是延迟更高。`tailscale ping 100.x.y.z` 显示 `via DERP` 表示走了中继，显示 `direct` 表示打洞成功。

## 3. 配对：出发前在局域网完成

1. 电脑打开配对面板：`http://127.0.0.1:3082/dsh-mobile/`（独立面板地址见 `C:\Users\29316\.dsh\mobile-gateway\panel-url.txt`）。
2. 面板的「连接地址」会列出当前可广告的地址：
   - `局域网`：`192.168.x.x` / `10.x` / `172.16-31.x`
   - `组网 / 100.64`：Tailscale 的 `100.x`
   - IPv6 ULA（如有）：`fd7a:...`
3. 点一个地址，二维码会以它为主地址重新生成；其余地址写进二维码的 `alt` 参数。
4. 手机 App「扫码配对」→ 自动连接并配对。
5. 配对成功后，App 保存全部地址；设置页「连接地址」可以看到列表，当前地址带勾。

手动输入时：

- 「电脑 IP」填主地址；
- 「备用地址」填其余地址，逗号分隔，例如 `100.101.102.103, fd7a:115c:a1e0::1`；
- 端口、指纹、6 位配对码从面板抄。

> 本阶段**不支持人不在电脑旁时的远程配对**。请在家/办公室先把 LAN + Tailscale 两个地址都配对进去；只配了 LAN 地址，出门后 LAN 失效就没有可用地址了。

## 4. 自动回退行为

App 的连接顺序：

1. `lastHost`（上次成功连接的地址）；
2. 其余已保存地址，按保存顺序；
3. 非最后一个地址最多等 **3 秒**；最后一个地址给 **12 秒**，避免慢网络或 DERP 中继被误判为失败；
4. 全部失败后进入退避重连（1s → 2s → … → 30s），每次重连仍按同样顺序尝试。

成功后把该地址记为 `lastHost` 并持久化。下次启动、切 Wi-Fi、关开飞行模式都从它开始，所以稳定场景下是秒连，不会每次都先等 LAN 超时。

IPv6 字面量会正确加方括号（`wss://[fd7a:...]:9450/mobile`），不会出现 `wss://fd7a:...:9450` 的歧义。

## 5. 校园网与普通网络的差异

校园网常见三层问题，逐层处理：

| 层 | 现象 | 处理 |
|---|---|---|
| AP 隔离 | 手机 ping 不到同网段电脑 | 走 Tailscale，不依赖二层互通 |
| 多层 NAT / CGNAT | 电脑没有公网可达地址，端口映射无效 | Tailscale 打洞或 DERP；不要做端口映射 |
| 地址段是 `100.64/10` | 旧版网关把它当公网拒绝 | 新默认白名单已包含 `100.64.0.0/10` |
| IPv6 只有部分网络可用 | 手机切到移动数据后 IPv6 不通 | 双栈保存；IPv4 `100.x` 兜底 |

普通家庭网络通常 LAN 直接可用；装了 Tailscale 也只是多一条备用路径，不影响局域网速度。

## 6. 安全边界与配置

默认允许的 CIDR（`plugin/src/util.ts` 的 `DEFAULT_ALLOWED_CIDRS`）：

```
127.0.0.0/8      10.0.0.0/8       172.16.0.0/12    192.168.0.0/16
169.254.0.0/16   100.64.0.0/10    ::1/128          fe80::/10        fc00::/7
```

需要调整时，在 profile 的 `cordis.patch.yml` 里改插件行的 `config.security.allowedCidrs`：

```yaml
- id: dsh-mobile-gateway
  config:
    security:
      allowedCidrs:
        - "127.0.0.0/8"
        - "10.0.0.0/8"
        - "172.16.0.0/12"
        - "192.168.0.0/16"
        - "169.254.0.0/16"
        - "100.64.0.0/10"
        - "::1/128"
        - "fe80::/10"
        - "fc00::/7"
```

改完重启 profile。非法 CIDR 会被忽略，不会让整张表失效。

`security.allowNonLan: true` 是显式逃生开关，会放行**所有**能路由到电脑的来源；除非你清楚暴露面，不要开。

建议的 Tailscale ACL（只在 tailnet 有共享用户时需要收紧；默认同一账号设备本来就互通）：

```json
{
  "acls": [
    { "action": "accept", "src": ["you@example.com"], "dst": ["your-pc:9450"] }
  ]
}
```

其余安全机制不变：TLS 1.3、自签证书 + SHA-256 指纹固定（App 不校验证书主机名，只认指纹）、设备令牌只存哈希、配对码 10 分钟 / 3 次错误、来源限流与审计。

**证书 SAN 说明**：证书只在首次生成时写入当时的网卡地址。后来新增的 Tailscale 地址不会自动进入 SAN，但 App 走指纹固定，不受影响；只有浏览器/`curl` 这类标准 TLS 客户端会报主机名不匹配。不要为了 SAN 删除证书——删除后指纹变化，所有设备都要重新配对。

## 7. WireGuard 替代方案

自建 WireGuard 也可以，只要满足：

- 电脑的 WireGuard 地址在 `10.0.0.0/8`（默认已允许），或把实际网段加进 `allowedCidrs`；
- 手机能路由到电脑的 WireGuard 地址；
- 配对时把该地址作为主地址或备用地址填入。

WireGuard 没有 DERP 式中继，双方都在对称 NAT 后可能打不通；这种网络环境仍建议 Tailscale。

## 8. 验证命令

```powershell
# 电脑侧：地址、在线状态、路径
tailscale ip -4
tailscale status
tailscale ping 100.x.y.z

# 电脑侧：网关监听与来源
netstat -ano | findstr ":9450"
Get-Content "$env:USERPROFILE\.dsh\mobile-gateway\audit.jsonl" -Tail 20

# 面板：确认 hosts 列表与 QR 的 alt
Invoke-RestMethod http://127.0.0.1:3082/dsh-mobile/status | ConvertTo-Json -Depth 5

# 手机侧（USB 调试时）
adb logcat -s flutter
```

`/status` 的 `server.hosts` 应同时出现 LAN 和 `100.x`；`qr.uri` 里应有 `alt=`。如果只有 LAN，先确认 Tailscale 已登录、网卡已启用。

## 9. 排障

| 现象 | 先查 | 处理 |
|---|---|---|
| 出门后一直「重连中」 | 手机 Tailscale 是否 Connected | 打开 Tailscale；`tailscale status` 看两端是否在线 |
| 只有 LAN 地址 | 面板 `hosts` 是否含 `100.x` | 电脑 Tailscale 未启动/未登录；重启 Tailscale 后刷新面板 |
| `tailscale ping` 通但 App 连不上 | 防火墙 9450；审计日志是否出现「拒绝非白名单来源」 | 放行入站 TCP；确认来源在 `allowedCidrs` |
| 走 DERP、延迟很高 | `tailscale ping` 是否 `via DERP` | 换网络/开 UPnP 打洞；DERP 可用但慢 |
| 切换网络后数秒才连上 | 正常：先试了失效的 LAN 地址 | 无需处理；成功后 `lastHost` 会更新 |
| 新增 Tailscale 地址后证书告警（浏览器） | SAN 不含新地址 | App 不受影响；标准客户端需重新生成证书并重配 |
| 旧版本 App 升级后仍能连 | `SavedDevice.fromJson` 兼容旧 `host` | 预期行为；首次成功后自动写入 `hosts` |

## 10. 已知限制

- 远程配对未实现；必须先在可直连的环境完成配对。
- 一台手机只保存一台电脑；多电脑需要多份配对数据（后续再做）。
- 公网直连默认关闭；需要时自行加 CIDR，并接受暴露风险。
- 证书 SAN 不随网卡变化自动更新；App 依赖指纹固定，标准 TLS 客户端需重建证书。
- Tailscale 的 DERP 中继受官方服务可用性影响；自建 WireGuard 无中继能力。
- 当前验证覆盖了 CIDR/配置/QR 单测，以及模拟器上的「不可达主地址 → 可达备用地址」配对与冷启动重连；真机 Tailscale / DERP 路径仍需现场复验。
