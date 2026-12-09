#!/bin/sh
# Platform packet steering for Rockchip armv8
# Applies a dedicated zero-contention 4-core IRQ/RPS pipeline on NanoPi R2S/R2C
# and delegates all other Rockchip boards to the standard OpenWrt script.

packet_steering="$1"
[ -n "$packet_steering" ] || packet_steering="$(uci -q get network.@globals[0].packet_steering)"
steering_flows="$(uci -q get network.@globals[0].steering_flows)"

board="$(cat /tmp/sysinfo/board_name 2>/dev/null)"

case "$board" in
friendlyarm,nanopi-r2s|\
friendlyarm,nanopi-r2s-plus|\
friendlyarm,nanopi-r2c|\
friendlyarm,nanopi-r2c-plus)
	;;
*)
	opts=""
	[ "${steering_flows:-0}" -gt 0 ] && opts="-l $steering_flows"
	exec /usr/libexec/network/packet-steering.uc $opts "$packet_steering"
	;;
esac

pin_irq() {
	local pattern="$1"
	local mask="$2"
	local irq

	for irq in $(grep -E "${pattern}\$" /proc/interrupts | sed 's/:.*//' | tr -d ' '); do
		[ -w "/proc/irq/${irq}/smp_affinity" ] && echo "$mask" > "/proc/irq/${irq}/smp_affinity"
	done
}

set_rps() {
	local dev="$1"
	local mask="$2"
	local flows="${3:-0}"
	local q

	for q in /sys/class/net/"${dev}"/queues/rx-*/rps_cpus; do
		[ -w "$q" ] && echo "$mask" > "$q"
	done
	for q in /sys/class/net/"${dev}"/queues/rx-*/rps_flow_cnt; do
		[ -w "$q" ] && echo "$flows" > "$q"
	done
}

# Re-assert hardware IRQ pinning now that interfaces are UP:
#   CPU 1 (mask 2): eth0 (RK3328 gmac2io / stmmac WAN)
#   CPU 2 (mask 4): eth1 (RK3328 DWC3/xHCI USB 3.0 -> RTL8153B LAN)
pin_irq "eth0" 2
pin_irq "xhci-hcd:usb[0-9]+" 4

# Pipeline forwarding / netfilter / flowtable / PPPoE onto CPUs 0 & 3 (mask 9),
# keeping CPU 1 dedicated to GMAC NAPI+GRO and CPU 2 dedicated to USB3/xHCI.
case "$packet_steering" in
0)
	phys_mask=0
	;;
2)
	phys_mask=f
	;;
*)
	phys_mask=9
	;;
esac

rfs_flows="${steering_flows:-0}"
[ "$phys_mask" = "0" ] && rfs_flows=0

set_rps "eth0" "$phys_mask" "$rfs_flows"
set_rps "eth1" "$phys_mask" "$rfs_flows"

# Avoid double-RPS IPI hops on stacked/virtual interfaces (already steered on eth0/eth1)
for vdev in /sys/class/net/br-* /sys/class/net/pppoe-* /sys/class/net/eth0.*; do
	[ -d "$vdev" ] || continue
	set_rps "$(basename "$vdev")" 0 0
done

exit 0
