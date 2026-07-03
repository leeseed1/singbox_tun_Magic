# 2026-07-03 性能/耗电审计

## 结论

- 非代理应用的主要分流在 sing-box TUN inbound 的 `include_package` / `exclude_package` 完成。白名单模式下,未选中的应用不进 TUN,没有每包用户态转发成本。
- `auto_redirect=true` 会在全局 OUTPUT 链挂 TCP 首包重定向规则。它让代理应用的 IPv4 TCP 避开 gVisor 数据面,但所有新 IPv4 TCP 连接的首包都会过一次 netfilter 匹配。这个成本通常很小,但不是绝对零。
- 只有启用代理/免流强制策略且需要 `package_name` 规则时,才会触发每连接包名识别。默认 `mixed_rule_priority=proxy` 时,普通代理优先不需要额外包名查找。
- BBR、XHTTP xmux、H3/UDP-native 都是 Beta 级优化:可能改善蜂窝高 RTT 下的吞吐或首连,也可能增加长连接保持、并发聚合后的重置影响。默认仍偏稳。

## 当前高性能路径

1. **入口分流**:TUN inbound 用系统包名/UID 能力决定哪些应用进入模块。白名单模式最省电。
2. **TCP 快路径**:`auto_redirect` 只加速 IPv4 TCP。UDP、IPv6、HTTP/3 不走这条快路径。
3. **DNS**:real-ip + `reverse_mapping=true` 保留域名路由能力;冷域名若走远程 DoH,耗时取决于代理链路。
4. **守护**:`watchdog` 阻塞在子进程 `wait`, `netwatch` 阻塞在 `ip monitor`,没有固定轮询测速。
5. **本地工具 DNS**:`magic-fetch` / `magicctl-go` 使用 Android libc resolver 构建,避免 Go 纯 resolver 在部分 Android 环境读到 `[::1]:53` 后域名解析失败。

## 可能的耗电点

- 核心运行时会维持 TUN、路由规则、API、DNS/cache 状态;即使没有代理应用流量,也不是完全关机态。
- `auto_redirect` 的 iptables/nat 规则会让非代理应用的新 IPv4 TCP 首包多一次规则匹配。
- `urltest`、手动测速、远程 DNS 都会产生主动网络请求;默认 `urltest.interval=10m`、`idle_timeout=1h` 是为了减少后台测速。
- XHTTP xmux 会保留底层 HTTP 连接。它能减少重复握手,但上游若周期性重置,并发复用会扩大一次重置影响。

## 空闲休眠 Beta

- `SBMAGIC_IDLE_SLEEP=true` 时,模块只在白名单模式下工作:白名单应用进程都不存在、Clash API 无活跃连接、TUN 字节数保持不变达到 `SBMAGIC_IDLE_SLEEP_IDLE_SECONDS` 后,停止核心/TUN/netwatch,watchdog 保持为 supervisor 等待唤醒;若本来由 init 托管,不会被休眠逻辑杀掉。
- 白名单 UID 会按包名单缓存,后续检查用 `ps` 一次性读取进程表,避免每轮扫描都调用包管理器或遍历 `/proc`。
- TUN 字节计数允许 4KB 以内抖动,避免控制包/地址维护的几十字节变化让休眠条件永远不成立。
- 已修复 `ensure_api_env` 在 api.env 无需重写时返回失败的问题;否则休眠监控会把连接数保守判定为 1,导致永远不休眠。
- `SBMAGIC_IDLE_SLEEP_BLOCK_WHITELIST=true` 时,休眠期间用 iptables/ip6tables owner match 阻断白名单 UID,防止核心启动前直连。核心启动完成后自动清理阻断规则。
- 唤醒不是零延迟:监控按 `SBMAGIC_IDLE_SLEEP_SCAN_INTERVAL` 检查白名单 UID 是否出现。命中后启动核心,API/TUN ready 后放行网络。
- 这个功能是省电/防泄漏取舍:休眠时白名单应用可能短暂无网;如果核心启动失败,白名单会保持阻断直到用户手动停用/修复。

## 排查方式

- WebUI 节点页“测速当前出口”:
  - `TCP 连接`:手机直连节点入口的 TCP 建连耗时。
  - `真延迟`:通过当前出站访问测试地址的 Clash API delay。
- `magicctl status`:
  - `strategy_process_lookup=true` 表示有包名策略查找。
  - `udp_native_mode` / `reject_quic` 判断 UDP/QUIC 当前处理方式。
  - `tcp_congestion_control_current` 查看 BBR 是否实际生效。
