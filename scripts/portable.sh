#!/usr/bin/env bash
# Experimental single-NIC endpoint capture: mirror only explicitly authorized IPv4 peers.
set -Eeuo pipefail
die(){ echo "$*" >&2; exit 1; }
[[ $EUID == 0 ]] || die "root required"
[[ $# == 1 ]] || die "usage: portable.sh start|stop|status"
exec 9>/run/so-portable.lock
flock -n 9 || die "another operation running"
state=/run/so-portable.state
vx=so-portable
if [[ $1 == stop ]]; then
  [[ -f $state ]] || exit 0
  read -r nic < "$state"
  for direction in ingress egress; do
    tc filter del dev "$nic" "$direction" protocol ip pref 49100 2>/dev/null || true
  done
  ip link del "$vx" 2>/dev/null || true
  rm -f "$state"
  exit 0
fi
if [[ $1 == status ]]; then
  [[ -f $state ]] || die "not started"
  read -r nic < "$state"
  ip -s link show "$vx"
  tc -s filter show dev "$nic" ingress
  tc -s filter show dev "$nic" egress
  exit 0
fi
[[ $1 == start ]] || die "unknown operation"
cfg=/etc/so-portable.conf
[[ -f $cfg && ! -L $cfg && $(stat -c '%u:%a' "$cfg") == 0:600 ]] || die "root-owned mode 0600 config required"
# shellcheck source=/dev/null
source "$cfg"
[[ ! -e $state ]] || die "already started"
[[ $CAPTURE_IF != "$TRANSPORT_IF" ]] || die "use WARP virtual interface for transport"
[[ $CAPTURE_IF =~ ^[a-zA-Z0-9_.-]{1,15}$ && $TRANSPORT_IF =~ ^[a-zA-Z0-9_.-]{1,15}$ ]] || die "invalid interface"
python3 - "$LOCAL_IP" "$PEER_IP" "$MONITORED_PEER" <<'PY'
import ipaddress,sys
local,remote,monitored=map(ipaddress.IPv4Address,sys.argv[1:])
assert len({local,remote,monitored})==3
assert not any(a.is_multicast or a.is_unspecified or a.is_loopback for a in (local,remote,monitored))
PY
[[ $VNI =~ ^[1-9][0-9]{0,7}$ ]] && (( VNI <= 16777215 )) || die "invalid VNI"
ip link show "$CAPTURE_IF" >/dev/null
route=$(ip -4 route get "$PEER_IP" from "$LOCAL_IP")
[[ " $route " == *" dev $TRANSPORT_IF "* ]] || die "peer must route via WARP"
! ip link show "$vx" >/dev/null 2>&1 || die "interface exists"
for direction in ingress egress; do
  ! tc filter show dev "$CAPTURE_IF" "$direction" | grep -q 'pref 49100' || die "filter priority occupied"
done
# Never mirror all physical traffic: only one explicit local test peer, not WARP edge traffic.
# The operator must verify that MONITORED_PEER is not any transport or orchestration endpoint.
ip link add "$vx" type vxlan id "$VNI" local "$LOCAL_IP" remote "$PEER_IP" dev "$TRANSPORT_IF" dstport 4789 nolearning
printf '%s\n' "$CAPTURE_IF" > "$state"
trap 'bash "$0" stop' ERR
ip link set "$vx" up
if ! tc qdisc show dev "$CAPTURE_IF" | grep -q clsact; then
  tc qdisc add dev "$CAPTURE_IF" clsact
fi
tc filter add dev "$CAPTURE_IF" ingress protocol ip pref 49100 flower src_ip "$MONITORED_PEER" action mirred egress mirror dev "$vx"
tc filter add dev "$CAPTURE_IF" egress protocol ip pref 49100 flower dst_ip "$MONITORED_PEER" action mirred egress mirror dev "$vx"
trap - ERR
