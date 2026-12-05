#!/usr/bin/env bash
set -Eeuo pipefail
die(){ echo "$*" >&2; exit 1; }
[[ $EUID == 0 ]] || die "root required"
cfg=/etc/so-mirror.conf
[[ -f $cfg && ! -L $cfg && $(stat -c '%u:%a' "$cfg") == 0:600 ]] || die "config must be root-owned mode 0600"
# shellcheck source=/dev/null
source "$cfg"
[[ ${ROLE:-} == sender || ${ROLE:-} == collector ]] || die "invalid role"
[[ ${VNI:-} =~ ^[1-9][0-9]{0,7}$ ]] && (( VNI <= 16777215 )) || die "invalid VNI"
for addr in "${LOCAL_IP:-}" "${PEER_IP:-}"; do
  python3 -c 'import ipaddress,sys; a=ipaddress.IPv4Address(sys.argv[1]); assert not (a.is_multicast or a.is_unspecified or a.is_loopback)' "$addr" || die "invalid IPv4"
done
[[ $LOCAL_IP != "$PEER_IP" ]] || die "peer equals local"
vx=so-vxlan
if [[ $ROLE == sender ]]; then src=$CAPTURE_IF; dst=$vx; else src=$vx; dst=$OUTPUT_IF; fi
physical=$CAPTURE_IF
[[ $ROLE != collector ]] || physical=$OUTPUT_IF
[[ $physical != "$TRANSPORT_IF" && $physical != "$vx" && $TRANSPORT_IF != "$vx" ]] || die "interfaces must be separate"
for iface in "$physical" "$TRANSPORT_IF"; do
  [[ $iface =~ ^[a-zA-Z0-9_.-]{1,15}$ ]] || die "invalid interface"
  ip link show dev "$iface" >/dev/null
done
# Dedicated interface only: reject configured IP addresses or bridge membership.
[[ -z $(ip -o addr show dev "$physical" scope global) ]] || die "capture/output interface has IP"
[[ ! -e /sys/class/net/$physical/master ]] || die "interface is enslaved"
state=/run/so-mirror
cleanup(){
  if [[ -f $state ]]; then
    read -r owned_src < "$state"
    tc qdisc del dev "$owned_src" clsact 2>/dev/null || true
    ip link del "$vx" 2>/dev/null || true
    rm -f "$state"
  fi
}
case ${1:-} in
stop) cleanup; exit 0;;
status) ip -s link show dev "$vx"; tc -s filter show dev "$src" ingress; exit 0;;
start) ;;
*) die "usage: mirror.sh start|stop|status";;
esac
[[ ! -e $state ]] || die "existing state; stop first"
! ip link show dev "$vx" >/dev/null 2>&1 || die "VXLAN already exists"
if [[ $ROLE == sender ]]; then
  ! tc qdisc show dev "$src" | grep -q clsact || die "existing clsact; refusing to modify"
fi
route=$(ip -4 route get "$PEER_IP" from "$LOCAL_IP")
[[ " $route " == *" dev $TRANSPORT_IF "* ]] || die "unexpected transport route"
ip link add "$vx" type vxlan id "$VNI" local "$LOCAL_IP" remote "$PEER_IP" dev "$TRANSPORT_IF" dstport 4789 nolearning
trap 'ip link del "$vx" 2>/dev/null || true' ERR
ip link set "$vx" up
ip link set "$physical" up
tc qdisc add dev "$src" clsact
printf '%s\n' "$src" > "$state"
trap cleanup ERR
tc filter add dev "$src" ingress matchall action mirred egress mirror dev "$dst"
trap - ERR
