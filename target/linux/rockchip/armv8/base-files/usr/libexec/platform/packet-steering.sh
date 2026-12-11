#!/bin/sh
# Platform packet steering for Rockchip armv8
# Applies board-specific IRQ/RPS policies on NanoPi R2S/R2C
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

wan_mask="$phys_mask"
lan_mask="$phys_mask"
if [ "$board" = friendlyarm,nanopi-r2s ] && [ "$phys_mask" = 9 ] && [ "$rfs_flows" = 0 ]; then
	profile="$(cat /var/run/r2s-benchmark/profile 2>/dev/null)" ||
		profile="$(uci -q get 'network.@globals[0].r2s_rps_profile')"
	if [ -z "$profile" ]; then
		profile='split'
		[ "$(uci -q get 'network.@globals[0].r2s_split_rps')" = 0 ] && profile=shared
	fi
	case "$profile" in
	direct) wan_mask=0; lan_mask=0 ;;
	split) wan_mask=8; lan_mask=1 ;;
	friendly) wan_mask=d; lan_mask=b ;;
	shared) ;;
	*) logger -t packet-steering "Unknown R2S profile: $profile; using shared" ;;
	esac
fi

set_rps eth0 "$wan_mask" "$rfs_flows"
set_rps eth1 "$lan_mask" "$rfs_flows"

# Avoid double-RPS IPI hops on stacked/virtual interfaces (already steered on eth0/eth1)
for vdev in /sys/class/net/br-* /sys/class/net/pppoe-* /sys/class/net/eth0.*; do
	[ -d "$vdev" ] || continue
	set_rps "$(basename "$vdev")" 0 0
done

exit 0
