# NAS (Synology, QNAP and others)

The image runs on NAS units, including those with old vendor kernels such as Synology DSM on 4.4. Such kernels are built without parts that a Linux distribution has: nftables, the WireGuard module, and several netfilter modules. The image detects that at start and adapts; you add two settings.

## What you set

| Setting | When | Why |
|---------|------|-----|
| `--device /dev/net/tun` | NAS kernels without the WireGuard module (most units on 4.4) | the image then carries the tunnel with userspace `wireguard-go`, which needs TUN ([details](Permissions#userspace-fallback-wireguard-go)) |
| `ALLOW_MISSING_IPTABLES_RULES=true` | Synology DSM on 4.4, or any host whose log shows the tunnel torn down right after `iptables-restore` | the kernel cannot load the modules behind `wg-quick`'s extra anti-leak rules; the container's own kill switch stays in place ([details](Firewall-Backends#allow_missing_iptables_rules)) |
| the `tun` module loaded on the host | with `wireguard-go`, if `/dev/net/tun` is missing on the NAS | a container cannot load kernel modules: load it once per boot as root (Synology: Control Panel → Task Scheduler → Triggered Task → Boot-up): `modprobe tun` (or `insmod /lib/modules/tun.ko`) |
| `CHECK_CONNECTION_CRON` | recommended with `wireguard-go` | nothing restarts `wireguard-go` if it dies; the check reconnects ([details](Automatic-Reconnection)) |

Everything else is the same as on any host: `NET_ADMIN` and `net.ipv4.conf.all.src_valid_mark=1` ([Permissions](Permissions)).

## Docker Compose

For Synology **Container Manager** (Project → Create, paste the file) or `docker compose` over SSH:

```yaml
services:
  vpn:
    image: azinchen/nordvpn-wg:latest
    cap_add:
      - NET_ADMIN
    devices:
      - /dev/net/tun
    sysctls:
      - net.ipv4.conf.all.src_valid_mark=1
    environment:
      - TOKEN=your_nordvpn_token_here
      - ALLOW_MISSING_IPTABLES_RULES=true
      - CHECK_CONNECTION_CRON=*/5 * * * *
      - NETWORK=192.168.1.0/24          # your LAN, to reach the apps' web UIs
    ports:
      - "8080:8080"                     # the app's port, published on the vpn container
    restart: unless-stopped

  app:
    image: lscr.io/linuxserver/qbittorrent:latest
    network_mode: "service:vpn"
    depends_on:
      - vpn
    restart: unless-stopped
```

The default bridge network works; the image routes the VPN server's traffic so that the tunnel also works without the netfilter modules it skips.

## What the image handles by itself

| On a NAS kernel without… | The image… | Log line |
|---|---|---|
| nftables | uses the legacy iptables backend, for its own rules and for `wg-quick` | `Using iptables backend: iptables-legacy` |
| the WireGuard module | falls back to `wireguard-go` (slower, more CPU) | `Missing WireGuard kernel module. Falling back to slow userspace implementation.` |
| the raw, CONNMARK and other netfilter modules | with `ALLOW_MISSING_IPTABLES_RULES=true`: skips `wg-quick`'s extra rules, keeps its own kill switch | `ALLOW_MISSING_IPTABLES_RULES enabled: restore failures will be tolerated` |
| a usable `ip6tables` | cuts IPv6 off for the container instead of firewalling it ([details](IPv6-Configuration#hosts-without-a-usable-ip6tables)) | `No usable ip6tables on this host` |
| the TTL target | skips `TTL_SET` / `TTL_INC` with a warning, the rest works ([details](VPN-Gateway-Mode#ttl-tuning-ttl_set--ttl_inc)) | `TTL_SET=... is not available: the host kernel cannot rewrite the TTL` |

`docker exec vpn network-diagnostic` shows the active backend and WireGuard engine.

## Tested

Every change to the image is tested on a Docker host with a NAS-like 4.4 kernel: legacy iptables only, no WireGuard module, and without the netfilter modules a NAS vendor kernel lacks. The tests cover the connection, the kill switch, local network access, published ports on a bridge network, reconnects and IPv6.

## Troubleshooting

See [Troubleshooting](Troubleshooting), in particular *Tunnel torn down right after `iptables-restore` (Synology and similar NAS)*.
