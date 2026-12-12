# NanoPi R2S PPPoE forwarding test

Build with `nanopi-r2s-pppoe.config`. The kernel change requires a new
image, not just updated scripts. With normal packet steering (`1`) and
`steering_flows=0`, the R2S now sends WAN ingress (`eth0`) to CPU3 and
LAN ingress (`eth1`) to CPU0. CPU1 and CPU2 still handle GMAC and USB
interrupts. A single destination lets the Rockchip kernel skip the RPS
hash when no receive flow steering table is installed. This shortcut
also applies to other single-CPU RPS queues on Rockchip, including
packets with no usable hash, which previously stayed on the ingress CPU.

Splitting directions may improve simultaneous upload and download, but
one busy direction can no longer spread multiple flows over both CPUs.
Compare both policies before deciding which to keep. Steering modes `0`
and `2`, and nonzero `steering_flows`, bypass the split policy.

## Experimental A53 + RTL8153B PPPoE receive accelerator

Rockchip patches 903 and 904 are included in new builds, with the GRO
accelerator **off by default** for clean A/B comparisons. It pairs two
hardware mechanisms on the NanoPi R2S:

1. **ARM64 CRC32C GRO bucketing (`r2s_pppoe`):** On the RK3328 GMAC,
   packets without an RX hash normally compete for one eight-entry GRO
   list. Before GRO, the accelerator uses ARM64 CRC32C over the inner
   addresses and ports, seeded by the PPPoE session ID, to select one of
   eight lists on the same NAPI instance. It does not set `skb->hash`,
   change RPS, skip checksum checks, or bypass PPPoE, firewall, or
   flowtable policy.
2. **RTL8153B hardware TSO alignment (`r2s_pppoe_gro_max=16354` +
   `rx-gro-list off` on `eth0` + `RTL8152_MAX_TX=8`):** The RTL8153B LAN
   NIC (`r8152`) supports hardware TSO (`GTSENDV4`/`GTSENDV6`) up to
   `agg_buf_sz - tx_desc` (`16384 - 8 = 16376` bytes), but stock
   fraglist GRO (`rx-gro-list on`, up to ~60 KiB) forces software
   segmentation into 10–42 individual skbs that overflow `r8152`'s
   `tx_qlen=10` and trap `r8152` TX work on CPU2 alongside `xhci-hcd`.
   When `r2s_pppoe_crc=1` is enabled, `nanopi-r2s-tune` disables
   `rx-gro-list` on `eth0` and patch 903 caps PPPoE session GRO merges
   to `16354` bytes (up to 11 TCP segments), letting forwarded PPPoE
   flows pass directly into RTL8153B hardware TSO while leaving LAN
   upload GRO uncapped. Patch 904 doubles `r8152` TX aggregation URBs
   from 4 to 8 (128 KiB in flight) to keep USB 3.0 TX pipelined.

The kernel checks the exact R2S device-tree compatible and accelerated
CRC32C support at boot. The bucket selector runs on unhashed PPPoE
session traffic on this board, including a single inline VLAN or a
stripped VLAN. It needs linear headers through the TCP ports. IPv4
options, fragments, IPv6 extension headers, UDP, padded frames and
discovery use the original bucket. Normal GRO still decides whether to
merge.

Flash a rebuilt image and verify `ethtool -k eth0` shows generic receive
offload on. Keep the steering profile, MTU and offload settings fixed.
On the LAN client run `iperf3 -c SERVER -R -P 16 -t 30 -O 3` against a
server beyond the PPPoE peer. During the run use `r2s-pppoe-check --sample`
twice on the router. Then enable between runs:

```sh
uci set 'network.@globals[0].r2s_pppoe_crc=1'
uci commit network
/etc/init.d/nanopi-r2s-tune reload
r2s-pppoe-check
```

Optional: override the PPPoE GRO byte cap (`0` disables the cap, default
`16354`) with `uci set 'network.@globals[0].r2s_pppoe_gro_max=16354'`.

Repeat the same test. `CRC requested: Y` confirms the switch, not use.
The eight cumulative bucket hit counts should increase across several
buckets under load. They count selections, not successful merges; check
the separate GRO batch statistics too. If counts stay flat, check for
`crc32` in `/proc/cpuinfo`, GRO on the physical WAN, and eligible traffic.
Compare at least three runs per setting, including `-P 1` as a control.
Compare retransmits, CPU1/CPU2 busy time, loaded latency and drops even
if both reach the link limit. To revert, repeat the UCI commands with
`r2s_pppoe_crc=0` (which also restores `rx-gro-list on` on `eth0`). No
reboot or PPP reconnect is required. Avoid changing buckets during
active tests.

Design references: FriendlyElec NanoPi R2S wiki (hardware specs),
Rockchip RK3328 datasheet v1.2 and TRM v1.1 part 1, chapters 4 and 22
(CPU and GMAC DMA), Linux networking documentation on scaling and
segmentation offloads. In Linux 6.18.66 see `stmmac_main.c` and
`enh_desc.c` for RX descriptor handling, `net/core/gro.c` for bucket
selection and `gro_max_size`, `drivers/net/usb/r8152.c` for
`RTL8152_MAX_TX`, `agg_buf_sz`, and `rtl8152_features_check()`, and
`lib/crc/arm64/crc32.h` for CPU feature dispatch.

## Select a profile

`direct` disables RPS (0/0), `split` uses 8/1, `shared` uses 9/9, and
`friendly` uses FriendlyWrt's d/b masks (exclude each NIC's own IRQ CPU).
Masks are hexadecimal, WAN then LAN. To persist a choice:

```sh
uci set 'network.@globals[0].r2s_rps_profile=friendly'
uci commit network
/etc/init.d/packet_steering reload
r2s-pppoe-check
```

Without a profile, the older `r2s_split_rps=0` still selects `shared`;
otherwise `split` is the default. Keep software flow offload enabled.
Neither the GMAC nor the USB Ethernet driver provides hardware flowtable
forwarding between these ports. NIC checksum and segmentation features
are separate from NAT/PPPoE flow offload.

## Automated comparison

On a wired LAN client with Python 3, OpenSSH and iperf3 supporting
`--bidir` and JSON, run the following against an iperf3 server you control
on the far side of the PPPoE link. Use a new output directory. Set
`packet_steering=1` and `steering_flows=0` on the router first.

```sh
python3 scripts/r2s-benchmark.py root@192.168.1.1 SERVER results --rounds 3 --ping --udp-rate 20M
```

This saturates the link. Each round tests one and four TCP streams up,
down and simultaneously (reported as upload / download), rotating the
starting profile. Optional `--ping` records loaded latency; `--udp-rate`
adds a 128-byte UDP upload at the specified payload rate. Compare loss in
the JSON, not just throughput. Each test saves raw JSON and a five-second
router sample. CPU busy is a percentage; temperatures are millidegrees C
and frequency is kHz. Compare medians at similar temperatures.

The SSH session verifies the active masks and overrides them in RAM only.
It restores configured steering on exit or disconnect. If forcibly killed,
after confirming no benchmark is running, remove `/var/run/r2s-benchmark/profile`,
remove the empty directory and reload `packet_steering`. Reboot also clears it.

## Manual checks

1. Run `r2s-pppoe-check` on the router. Verify IRQ assignments, RPS masks,
   CPU frequency, temperature and that your test traffic is offloaded.
2. Use a wired LAN client and an iperf3 server beyond the PPPoE peer, not
   the router itself. From the client run `iperf3 -c SERVER -t 30 -O 3`,
   then repeat with `-R` and with `--bidir`. Repeat all three with `-P 4`.
3. During each run, execute `r2s-pppoe-check --sample` on the router.
   It reports five-second per-CPU softnet deltas. Watch for drops and
   increasing `time_squeeze` (budget or time limit reached). `received_rps`
   counts RPS notifications, not packets. Record throughput, retransmits
   and loaded ping latency alongside these counters.
4. During a TCP download, check `PPPoE GRO` for completed receive batches,
   segments within those batches, and mean segments per batch. These
   system-wide counters exclude unmerged packets; zero means no successful
   completions during the sample, not necessarily that GRO is disabled.

## Optional RTL8153 RX aggregation

Leave unset for driver defaults. The Linux 6.18 r8152 driver takes the
raw `rx-usecs` value in **nanoseconds** for this timer. Do not copy these
numbers to other drivers. Supported presets are 15000, 30000, 60000 and
85000. Larger batches can trade latency for fewer USB completions. Test
one value at a time; changing it can briefly stop LAN traffic.

```sh
uci set 'network.@globals[0].r2s_usb_rx_ns=30000'
uci commit network
reboot
```

Verify with `ethtool -c eth1`. Delete `network.@globals[0].r2s_usb_rx_ns`,
commit and reboot to restore the driver default. Normal interface reloads
do not change the timer.

## Optional RFC 4638

Only use if the ISP and every intermediate link support the larger frame.
From a local LAN session run `r2s-pppoe-mtu 1500`. This stages 1508 on
eth0 and the WAN VLAN if present, and 1500 on the PPPoE `wan` interface.
The helper only accepts `eth0` or `eth0.VID` and a clean UCI network state.
Review `uci changes network`; discard with `uci revert network` or apply
with `uci commit network && /etc/init.d/network reload` (interrupts WAN).
Verify the negotiated MTU using `ip link show pppoe-wan` and a Linux LAN
client's `ping -4 -M do -s 1472 SERVER` to a host that answers ICMP.
To return to standard sizes, run `r2s-pppoe-mtu 1492` and apply again.
This sets lower devices to 1500; save any custom values before testing.
