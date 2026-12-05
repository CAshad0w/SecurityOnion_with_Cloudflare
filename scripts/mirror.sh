#!/usr/bin/env bash
set -Eeuo pipefail
die(){ echo "$*" >&2; exit 1; }
[[ $EUID == 0 ]] || die "root required"
exec 9>/run/so-mirror.lock
flock -n 9 || die "operation in progress"
vx=so-vxlan
state=/run/so-mirror
cleanup(){
  [[ -f $state ]] || return 0
  local src
  read -r src < "$state"
  if [[ $src != none ]]; then
    tc filter del dev "$src" ingress pref 49100 2>/dev/null || true
  fi
  if [[ $(cat /sys/class/net/$vx/ifalias 2>/dev/null || true) == so-mirror-owned ]]; then
    ip link del "$vx"
  fi
  rm -f "$state"
}
case ${1:-} in
stop) cleanup; exit 0;;
status) ip -s link show "$vx"; exit 0;;
start) ;;
*) die "usage: mirror.sh start|stop|status";;
esac
cfg=/etc/so-mirror.conf
[[ -f $cfg && ! -L $cfg && $(stat -c '%u:%a' "$cfg") == 0:600 ]] || die "root-owned mode 0600 config required"
# shellcheck source=/dev/null
source "$cfg"
[[ ${ROLE:-} == sender || ${ROLE:-} == receiver || ${ROLE:-} == collector ]] || die "invalid role"
[[ ${VNI:-} =~ ^[1-9][0-9]{0,7}$ ]] && (( VNI <= 16777215 )) || die "invalid VNI"
python3 - "$LOCAL_IP" "$PEER_IP" <<'PY'
import ipaddress,sys
a,b=map(ipaddress.IPv4Address,sys.argv[1:])
assert a!=b and not any(x.is_multicast or x.is_unspecified or x.is_loopback for x in (a,b))
PY
[[ ! -e $state ]] || die "stop first"
! ip link show "$vx" >/dev/null 2>&1 || die "VXLAN exists"
route=$(ip -4 route get "$PEER_IP" from "$LOCAL_IP")
[[ " $route " == *" dev $TRANSPORT_IF "* ]] || die "unexpected transport route"
src=none
if [[ $ROLE == sender || $ROLE == collector ]]; then
  if [[ $ROLE == sender ]]; then physical=$CAPTURE_IF; src=$physical; dst=$vx; else physical=$OUTPUT_IF; src=$vx; dst=$physical; fi
  [[ $physical != "$TRANSPORT_IF" && $physical != "$vx" ]] || die "interfaces must be separate"
  ip link show "$physical" >/dev/null
  [[ -z $(ip -o addr show dev "$physical" scope global) && ! -e /sys/class/net/$physical/master ]] || die "dedicated unnumbered interface required"
  if [[ $ROLE == sender ]]; then
    [[ $physical != "${UPLINK_IF:-$TRANSPORT_IF}" ]] || die "capture cannot be uplink"
    ! tc filter show dev "$physical" ingress | grep -q 'pref 49100' || die "filter priority occupied"
    ip link set "$physical" up promisc on
  else
    ip link set "$physical" up
  fi
fi
ip link add "$vx" type vxlan id "$VNI" local "$LOCAL_IP" remote "$PEER_IP" dev "$TRANSPORT_IF" dstport 4789 nolearning
trap 'ip link del "$vx" 2>/dev/null || true' ERR
ip link set "$vx" alias so-mirror-owned
printf '%s\n' "$src" > "$state"
trap cleanup ERR
ip link set "$vx" up promisc on
if [[ $src != none ]]; then
  if ! tc qdisc show dev "$src" | grep -q clsact; then tc qdisc add dev "$src" clsact; fi
  tc filter add dev "$src" ingress pref 49100 matchall action mirred egress mirror dev "$dst"
fi
trap - ERR
