# Security Onion over Cloudflare Zero Trust

A lab guide for sending mirrored network traffic to a remote Security Onion
sensor using Cloudflare Tunnel, WARP, and VXLAN.

## Why this design

The original guide used an OpenVPN TAP bridge to carry mirrored Ethernet
frames to the sensor. Cloudflare Tunnel and WARP provide a routed IP path.
This design uses VXLAN to carry those Ethernet frames over that path.

## Lab status

**Draft.** See [Testing](#testing) for the end-to-end checks.

# Architecture

```
 MONITORED MACHINE                         CLOUDFLARE EDGE                    IDS SERVER
┌───────────────────────────┐          ┌─────────────────────┐        ┌───────────────────────────┐
│ eth0 (monitored traffic)  │          │  Zero Trust org     │        │ cloudflared (outbound     │
│   │ daemonlogger mirror   │          │  Gateway resolver   │        │  only, no open ports)     │
│   ▼                       │  WARP    │  .internal DNS      │ tunnel │   │                       │
│ vxlan0 ── UDP 4789 ───────┼──────────┼─────────────────────┼────────┼──►vxlan0                  │
│ (L2 frames in UDP)        │ (L3 path │  Access policies    │ (QUIC) │   │                       │
│                           │  via     │                     │        │   ▼                       │
│ WARP client               │  edge)   │                     │        │ Security Onion sniffs     │
│ (enrolled in ZT org)      │          │                     │        │ vxlan0 (or br0+vxlan0)    │
└───────────────────────────┘          └─────────────────────┘        └───────────────────────────┘
```

* Management plane (SSH, Security Onion web UI): reachable only via the tunnel /
  Access, addressed as `ids.yourteam.internal`.
* Data plane (mirrored packets): VXLAN UDP between the client and the IDS server's
  private IP, routed over the Cloudflare private network.


# Table of Contents

* [Overview](#overview)
* [Why the architecture changes with Cloudflare](#why-the-architecture-changes-with-cloudflare)
* [Architecture](#architecture)
* [Prerequisites](#prerequisites)
* [Server (IDS) Machine Setup](#server-ids-machine-setup)
    * [Base OS and firewall](#base-os-and-firewall)
    * [Install Security Onion 3.2](#install-security-onion-32)
    * [Install cloudflared and create the tunnel](#install-cloudflared-and-create-the-tunnel)
    * [Route the private network through the tunnel](#route-the-private-network-through-the-tunnel)
    * [Publish the Security Onion web UI (optional)](#publish-the-security-onion-web-ui-optional)
    * [Create the VXLAN receiver for mirrored traffic](#create-the-vxlan-receiver-for-mirrored-traffic)
* [Client (Monitored) Machine Setup](#client-monitored-machine-setup)
    * [Option A: WARP client (recommended for endpoints)](#option-a-warp-client-recommended-for-endpoints)
    * [Option B: WARP Connector (for subnets/site-to-site)](#option-b-warp-connector-for-subnetssite-to-site)
    * [Mirror traffic into the VXLAN tunnel](#mirror-traffic-into-the-vxlan-tunnel)
    * [Run the mirror as a systemd service](#run-the-mirror-as-a-systemd-service)
* [Internal DNS with .internal](#internal-dns-with-internal)
    * [Option 1: Cloudflare Internal DNS zones](#option-1-cloudflare-internal-dns-zones)
    * [Option 2: Resolver policies to a private DNS server](#option-2-resolver-policies-to-a-private-dns-server)
    * [Option 3: Local Domain Fallback](#option-3-local-domain-fallback)
* [Zero Trust access policies](#zero-trust-access-policies)
* [Testing](#testing)
* [MTU and performance notes](#mtu-and-performance-notes)
* [How it works](#how-it-works)
* [Comparison with the original OpenVPN design](#comparison-with-the-original-openvpn-design)

# Overview

The goal is unchanged from the original guide: an IDS that can be hooked up to multiple
machines and used to remotely monitor traffic going to/from those machines.

What changes:

* **OpenVPN server + PKI (EasyRSA, certs, static TLS keys)** → replaced by **cloudflared
  tunnels and WARP device enrollment**. No inbound ports, no certificate authority to
  babysit, no key zip files to scp around.
* **Public IP + open UDP/1194** → the IDS server needs **zero inbound ports open**
  (not even SSH, if you use Access-over-tunnel).
* **`remote <ip-addr> 1194` in client configs** → replaced by **`.internal` hostnames**
  resolved by Cloudflare Gateway (or a private resolver), so nothing is pinned to an IP.
* **The layer-2 tap/bridge traffic mirror** → replaced by **VXLAN encapsulation over the
  Cloudflare private-network path** (this is the one place a direct swap is impossible —
  see the next section).

Server setup:
* Start with **Oracle Linux 9** — Security Onion 3.2 only supports Oracle Linux 9,
  installed from the ISO. There is no network-install path and no Ubuntu/Debian
  option (unlike 2.4, where Ubuntu was viable).
* Install and set up Security Onion 3.2
* Install `cloudflared`, create a tunnel, and route a private CIDR through it
* Create a VXLAN receiver interface and hand it to Security Onion as a sniffing interface

Client setup:
* Enroll the device in your Zero Trust org with WARP (or deploy a WARP Connector for a subnet)
* Mirror interface traffic into a VXLAN tunnel pointed at the IDS server's private IP
* Optionally reference the IDS by an `.internal` hostname instead of an IP

# Why the architecture changes with Cloudflare

The original design used an OpenVPN **tap** device attached to a Linux bridge (`br0`).
That is a **layer-2** tunnel: raw Ethernet frames mirrored by `daemonlogger` on the
client were carried, frame-for-frame, into the bridge on the IDS server.

Cloudflare Tunnel and WARP are **not** layer-2 transports:

* `cloudflared` proxies TCP/UDP/ICMP at layer 3/4 through Cloudflare's edge.
* WARP is a layer-3 (IP) on-ramp; it routes IP packets, not Ethernet frames.
* There is no tap-style bridging; you cannot `brctl addif` a WARP interface.

> [!note] What about Cloudflare Network Interconnect (CNI)?
> Cloudflare's own docs list [Network Interconnect](https://developers.cloudflare.com/network-interconnect/)
> as operating at Layers 1-2, which can sound like an Ethernet-bridging option. It isn't
> one for this use case: CNI's "Layer 2" is about the *on-ramp* — a private physical
> cross-connect or a partner circuit (e.g. via Megaport/Console Connect) that gets a
> router directly into a Cloudflare facility instead of over the public Internet. Once
> traffic is inside, Magic WAN/Magic Transit still route it as IP (GRE/IPsec tunnels,
> segmentation only at L3/L4) — CNI does not extend a customer's Ethernet broadcast
> domain between two sites anywhere on Cloudflare's network. If a Cloudflare engineer
> mentions "layer 2" support, this CNI on-ramp distinction is almost certainly what
> they mean, not a `tap`/bridge-equivalent service. (Checked against Cloudflare's
> current docs as of August 2026.)

So the mirrored-traffic path needs its own encapsulation. **VXLAN** solves this cleanly:
it wraps layer-2 frames inside UDP/IP packets (default port 4789), and those UDP packets
ride the Cloudflare private-network path like any other IP traffic. The result is the
same as the old design — the IDS sees the client's raw frames — but the transport
underneath is Cloudflare instead of OpenVPN. (AWS Traffic Mirroring uses VXLAN for
exactly this reason.)

Cloudflare pieces used, and what each replaces:

| Cloudflare component | Replaces (from original guide) |
|---|---|
| `cloudflared` tunnel on the IDS server | OpenVPN server, open port 1194, public IP exposure |
| WARP client / WARP Connector on monitored machines | OpenVPN client, `.ovpn` profiles, cert/key distribution |
| Cloudflare Gateway + Internal DNS (`.internal`) | Hardcoded `remote <ip-addr>` and `push "dhcp-option DNS 8.8.8.8"` |
| Zero Trust Access policies + device posture | `tls-auth` static key + client certificates |
| VXLAN over the WARP/tunnel private network | OpenVPN `dev tap` + `br0` bridge |



# Prerequisites

* A Cloudflare account with **Zero Trust** enabled (the free tier covers up to 50 users
  and includes tunnels, WARP, Gateway, and split tunnels — enough for this lab; verify
  current limits and which features, e.g. Internal DNS zones or resolver policies, may
  require a paid plan).
* A Zero Trust **team domain** (e.g. `yourteam.cloudflareaccess.com`).
* A cloud VM for the IDS running **Oracle Linux 9** — Security Onion 3.2's only
  supported OS (ISO install only; no network install, no Ubuntu/Debian). Minimums:
  **EVAL** wants 4 cores / 8 GB RAM / 200 GB disk / 2 NICs (lightest option — skips
  Logstash/Redis); **STANDALONE** wants 4 cores / 24 GB RAM (32 GB+ recommended once
  you're watching real traffic) / 200 GB disk / 2 NICs. Both are heavier than the
  2016-era SO, and STANDALONE is well above 2.4's old ~12 GB eval guidance.
* Ubuntu 22.04 or 24.04 on the **monitored (client)** machine — commands below assume
  Ubuntu there, since it's independent of Security Onion's OS requirement. The **IDS
  server** must be Oracle Linux 9, so its commands below use `dnf`/`firewalld` instead
  of `apt`/`ufw`.

# Server (IDS) Machine Setup

## Base OS and firewall

Create a nonroot sudo user if your Oracle Linux 9 image doesn't have one already.
Oracle Linux uses the `wheel` group for sudo access — the same `wheel`-group step the
*original* 2016 OpenVPN guide used, and which the 2.4-era Ubuntu rewrite called
unnecessary. It's back, purely because the base OS changed under Security Onion 3.2:

```
sudo useradd -m <user>
sudo usermod -aG wheel <user>
sudo passwd <user>
```

Firewall: this is the headline improvement, and Oracle Linux's `firewalld` gets you
the same result Ubuntu's `ufw` did. Because `cloudflared` makes **outbound**
connections only, you can deny all inbound traffic:

```
sudo systemctl enable --now firewalld
sudo firewall-cmd --set-default-zone=drop
# Allow VXLAN from the WARP/CGNAT and virtual-network ranges only.
# WARP clients appear from the CGNAT range 100.96.0.0/12 by default; adjust
# to the source range you actually see (check with tcpdump once connected).
sudo firewall-cmd --permanent --zone=drop --add-rich-rule='rule family="ipv4" source address="100.64.0.0/10" port port="4789" protocol="udp" accept'
sudo firewall-cmd --reload
```

(`firewalld`'s zone model only filters *inbound* traffic — there's no `ufw`-style
"default allow outgoing" line needed, outbound is unrestricted by default.)

> [!warning] Lock yourself out check
> **No port 22 and no port 1194.** SSH comes in over the tunnel (below). Keep a
> cloud-console/serial fallback until you've confirmed tunnel SSH works, then remove
> any temporary SSH allowance.

## Install Security Onion 3.2

The 2016-era `ppa:securityonion/stable` + `sosetup` workflow in the original guide is
long dead, and so is 2.4's Ubuntu-friendly install path. Security Onion 3.2 is a
ground-up rebuild that **only runs on Oracle Linux 9** — no network install, no other
supported distro. (2.4 is still around in parallel until its EOL on 2026-10-01, but
3.x is the line to build new deployments on.) Follow the current official docs at
<https://docs.securityonion.net/en/3/main/installation/> — in short:

1. Download and verify the Security Onion 3.2 ISO, then boot it on the VM. If you'd
   rather not hand-roll the Oracle Linux ISO boot, Cloudflare-independent official
   cloud marketplace images (AWS/Azure/GCP) are documented alongside the ISO path.
2. Setup normally launches automatically on first login; if it doesn't, run it
   manually: `sudo SecurityOnion/setup/so-setup iso`.
3. Choose an **EVAL** (4 cores / 8 GB RAM minimum — lightest option, skips
   Logstash/Redis) or **STANDALONE** (4 cores / 24 GB RAM minimum, 32 GB+
   recommended) install for this use case.
4. When asked for the **monitor (sniffing) interface**, you will eventually give it
   the VXLAN-facing interface created below. If you install SO before creating
   `vxlan0`, add it afterward with `so-monitor-add`, which attaches interfaces to
   `bond0` for sniffing — note that the official cloud marketplace images sniff
   interfaces directly instead of using `bond0`, so the exact step depends on which
   install path you took.
5. When asked which IPs may access the web UI, allow the WARP/CGNAT source range
   (e.g. `100.64.0.0/10`) or the tunnel's virtual network range, since all management
   access arrives via Cloudflare.

## Install cloudflared and create the tunnel

Install `cloudflared` from Cloudflare's package repo (Oracle Linux 9 uses `dnf`, not
`apt`):

```
sudo dnf config-manager --add-repo https://pkg.cloudflare.com/cloudflared.repo
sudo dnf install -y cloudflared
```

Create the tunnel. The dashboard flow (Zero Trust → Networks → Tunnels → Create a
tunnel → Cloudflared) is easiest: it gives you a one-line install command containing a
token. Or do it from the CLI:

```
cloudflared tunnel login
cloudflared tunnel create ids-tunnel
```

Run it as a service:

```
sudo cloudflared service install <TOKEN-from-dashboard>
sudo systemctl enable --now cloudflared
```

Confirm the tunnel shows **Healthy** in the dashboard. The tunnel connects out via
QUIC — required later for proxying UDP (VXLAN, DNS) through it.

## Route the private network through the tunnel

Decide on a private CIDR for the IDS side, e.g. the server's VPC subnet
`10.101.0.0/24` (kept from the original guide for continuity — here it's the server's
routable subnet, not a pool of VPN-assigned client addresses).

In **Zero Trust → Networks → Tunnels → ids-tunnel → Private Network**, add the route
`10.101.0.0/24`.

Then make WARP clients actually send that range through Cloudflare:

1. **Settings → WARP Client → Device settings → (your profile) → Split Tunnels.**
2. In the default **Exclude** mode, WARP excludes all RFC 1918 space. Remove/narrow
   the `10.0.0.0/8` exclusion so that `10.101.0.0/24` is *not* excluded (the dashboard
   lets you delete `10.0.0.0/8` and re-add the sub-ranges you still want excluded).
3. **Settings → Network → Firewall**: enable the Gateway proxy for **TCP**, **UDP**
   (required for VXLAN and DNS), and **ICMP** (nice for ping tests).

## Publish the Security Onion web UI (optional)

Two ways to reach the SO web UI:

* **Private-network way (recommended here):** just browse to
  `https://10.101.0.x` (or `https://ids.yourteam.internal` once DNS is set up) from any
  WARP-enrolled device. Nothing is published to the Internet at all.
* **Public hostname + Access way:** add a Published Application on the tunnel mapping
  `so.yourdomain.com → https://localhost` with `noTLSVerify: true` (SO uses a
  self-signed cert), and put a Cloudflare Access policy in front of it. Use this if you
  want browser access from devices that can't run WARP.

For SSH, likewise either connect to the private IP over WARP, or publish
`ssh://localhost:22` as an Access application and use `cloudflared access ssh` /
browser-rendered SSH.

## Create the VXLAN receiver for mirrored traffic

This replaces the old `br0` + `up.sh`/`down.sh` bridge scripts. Create a VXLAN
interface that terminates mirrored frames from clients:

```
sudo tee /etc/systemd/system/vxlan-ids.service >/dev/null <<'EOF'
[Unit]
Description=VXLAN receiver for mirrored IDS traffic
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
# VNI 101; listen on the server's private IP; standard VXLAN port 4789
ExecStart=/usr/sbin/ip link add vxlan0 type vxlan id 101 dstport 4789 local 10.101.0.10 nolearning
ExecStart=/usr/sbin/ip link set vxlan0 up promisc on
# Disable offloads so the sensor sees raw frames (same rationale as the original guide)
ExecStart=/bin/sh -c 'for i in rx tx sg tso ufo gso gro lro; do ethtool -K vxlan0 $i off || true; done'
ExecStop=/usr/sbin/ip link del vxlan0

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now vxlan-ids.service
```

(Replace `10.101.0.10` with the IDS server's private IP.)

Give `vxlan0` to Security Onion as the **sniffing interface**. If you prefer to keep
the original guide's bridge topology (useful if multiple VXLAN VNIs feed one sensor
interface), create `br0` with systemd-networkd or netplan and attach `vxlan0` to it,
then have SO sniff `br0` — functionally identical to the old design, minus OpenVPN.

# Client (Monitored) Machine Setup

## Option A: WARP client (recommended for endpoints)

Install the Cloudflare One agent (WARP) on Linux:

```
curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg | sudo gpg --yes --dearmor --output /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/cloudflare-client.list
sudo apt update && sudo apt install -y cloudflare-warp
```

Enroll it in your Zero Trust org (this replaces the entire `clientuser.zip` cert
distribution flow from the original guide):

```
warp-cli registration new --org yourteam   # older builds: warp-cli teams-enroll yourteam
warp-cli connect
```

Complete the browser/device-enrollment step per your org's device enrollment rules.
Verify connectivity to the IDS:

```
ping 10.101.0.10
```

## Option B: WARP Connector (for subnets/site-to-site)

If the monitored machine can't run WARP, or you're monitoring a whole subnet, deploy a
**WARP Connector** on a Linux box in that subnet (Zero Trust → Networks → Tunnels →
Create a tunnel → WARP Connector). It provides bidirectional site-to-site routing, so
the VXLAN UDP stream from any host in the subnet can reach `10.101.0.0/24` without
per-host agents.

## Mirror traffic into the VXLAN tunnel

Create the client-side VXLAN interface pointed at the IDS server, then mirror `eth0`
into it. Two ways to mirror:

**Way 1 — `tc` mirred (kernel-native, replaces daemonlogger):**

```
# VXLAN endpoint aimed at the IDS server's private IP
sudo ip link add vxlan0 type vxlan id 101 dstport 4789 remote 10.101.0.10 nolearning
sudo ip link set vxlan0 up mtu 1300

# Mirror all ingress + egress on eth0 into vxlan0
sudo tc qdisc add dev eth0 clsact
sudo tc filter add dev eth0 ingress matchall action mirred egress mirror dev vxlan0
sudo tc filter add dev eth0 egress  matchall action mirred egress mirror dev vxlan0
```

**Way 2 — daemonlogger (closest to the original guide):**

```
sudo apt -y install daemonlogger
sudo ip link add vxlan0 type vxlan id 101 dstport 4789 remote 10.101.0.10 nolearning
sudo ip link set vxlan0 up mtu 1300
sudo daemonlogger -d -i eth0 -o vxlan0 'not port 4789 and not port 2408 and not port 443'
```

> [!important] Filter change from the original guide
> The BPF filter is no longer `'not port 1194'`.

You must now exclude
the **VXLAN port (4789)** and ideally WARP's own transport (UDP 2408 / 443) instead of
OpenVPN's 1194, or the mirror will feed its own tunnel traffic back into itself.
The `tc` approach needs the same care — either filter with a flower match instead of
matchall, or accept the tunnel-in-tunnel noise and filter in SO. The simplest robust
filter: mirror only what you care about, e.g. `not host 10.101.0.10`.

## Run the mirror as a systemd service

Equivalent of the original guide's "Start OpenVPN as a Service" section:

```
sudo tee /etc/systemd/system/ids-mirror.service >/dev/null <<'EOF'
[Unit]
Description=Mirror eth0 into VXLAN toward IDS
After=network-online.target warp-svc.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/ip link add vxlan0 type vxlan id 101 dstport 4789 remote 10.101.0.10 nolearning
ExecStart=/usr/sbin/ip link set vxlan0 up mtu 1300
ExecStart=/usr/sbin/tc qdisc add dev eth0 clsact
ExecStart=/usr/sbin/tc filter add dev eth0 ingress matchall action mirred egress mirror dev vxlan0
ExecStart=/usr/sbin/tc filter add dev eth0 egress matchall action mirred egress mirror dev vxlan0
ExecStop=/usr/sbin/tc qdisc del dev eth0 clsact
ExecStop=/usr/sbin/ip link del vxlan0

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now ids-mirror.service
```

The old guide's `sed` hack to inject `--script-security 2` into the OpenVPN unit file,
and the up.sh/down.sh scripts, are all gone — there's no OpenVPN client at all.

# Internal DNS with .internal

The original guide hardcoded `remote <ip-addr> 1194` and pushed `8.8.8.8` as DNS.
With Cloudflare you can name everything under `.internal` (a TLD ICANN reserved for
private use, so it will never resolve on the public Internet) and let Gateway resolve
it for enrolled devices. Three options, in order of preference:

## Option 1: Cloudflare Internal DNS zones

Cloudflare's **Internal DNS** lets you create DNS zones that are only queryable by the
Gateway resolver — i.e., only WARP-enrolled devices in your org can resolve them.

1. In the Cloudflare dashboard, create an internal zone, e.g. `yourteam.internal`.
2. Add records:
   * `ids.yourteam.internal    A  10.101.0.10`
   * `so.yourteam.internal     A  10.101.0.10` (web UI)
3. In **Zero Trust → Gateway → Resolver policies**, create a policy that resolves
   queries for `yourteam.internal` using Internal DNS. (Check your plan — resolver
   policies/Internal DNS are Enterprise-tier features at time of writing; if that's out
   of reach, use Option 3.)

Now clients can use `remote`-style references by name everywhere:

```
sudo ip link add vxlan0 type vxlan id 101 dstport 4789 \
  remote $(getent hosts ids.yourteam.internal | awk '{print $1}') nolearning
```

(VXLAN itself wants an IP, so resolve at setup time as above; the web UI and SSH can
use the hostname directly.)

## Option 2: Resolver policies to a private DNS server

If you already run an internal DNS server (bind, Pi-hole, AD DNS) on the IDS-side
network, connect it via the same cloudflared tunnel (make sure the tunnel uses QUIC so
UDP/53 proxies correctly), then create a **resolver policy** sending `*.internal`
queries to that private resolver's IP. Gateway forwards enrolled devices' `.internal`
lookups over the tunnel to your server.

## Option 3: Local Domain Fallback

The lightweight/free option: in **Settings → WARP Client → (profile) → Local Domain
Fallback**, add `yourteam.internal` pointing at your private DNS server's IP (reachable
over the tunnel/WARP). The WARP client then sends those queries directly to your
resolver instead of Gateway. Less visibility (no Gateway DNS logs for these queries)
but works on every plan. Note Local Domain Fallback rules are evaluated before
resolver policies if both exist.

# Zero Trust access policies

What replaced the old static-TLS-key + client-cert trust model:

* **Device enrollment rules** (Settings → WARP Client) control which users/devices can
  join the org at all — this is your new "who gets a client cert."
* **Gateway network policies** can restrict which enrolled devices may reach
  `10.101.0.10` on 4789/udp (sensor feed) vs 443/tcp (web UI) vs 22/tcp (SSH).
* **Access policies** on any published hostname add identity + MFA in front of the SO
  web UI.
* **Device posture checks** (disk encryption, OS version) can gate sensor machines.

A sensible minimal policy set:

1. Allow UDP 4789 to `10.101.0.10` only from the sensor device group.
2. Allow TCP 443/22 to `10.101.0.10` only from the analyst device group.
3. Default-deny everything else to `10.101.0.0/24`.

# Testing

Mirrors the original guide's test plan, with interface names updated:

* On the monitored machine, `eth0` and `vxlan0` show the same traffic
  (because tc/daemonlogger mirrors `eth0` onto `vxlan0`):

```
sudo tcpdump -vvi eth0 not port 4789 and not port 22
sudo tcpdump -vvi vxlan0 not port 4789 and not port 22
```

* On the IDS machine, `vxlan0` shows the client's frames arriving:

```
sudo tcpdump -vvi vxlan0 not port 22
```

* End-to-end: generate identifiable traffic on the client
  (`curl http://example.com`) and confirm it appears in `tcpdump` on the IDS's
  `vxlan0`, then in Security Onion's alerts/hunt interface.
* Check WARP status on the client: `warp-cli status` should show Connected, and
  `ip route get 10.101.0.10` should go via the CloudflareWARP interface.
* Gateway logs (Zero Trust → Insights → Logs → Network) should show UDP 4789 flows
  to the IDS if traffic is proxying correctly.

# MTU and performance notes

Two honest caveats versus the OpenVPN original:

* **Double encapsulation.** Mirrored frames are wrapped in VXLAN (+50 bytes) and then
  in WARP's WireGuard-based transport (+~60 bytes) before hitting the wire. Set the
  client `vxlan0` MTU conservatively (1300 above) so mirrored full-size frames don't
  fragment. Frames larger than the VXLAN MTU get truncated/dropped in the mirror —
  if you must capture jumbo/full frames, lower the monitored host's MTU or accept
  snap-length-style loss.
* **Throughput & egress cost.** Every mirrored byte transits Cloudflare's edge and
  your cloud provider's ingress. For a busy interface this adds latency and (on the
  client's network) doubles upstream bandwidth use, same as the original design — but
  now it also flows through Gateway's proxy. For heavy links, consider mirroring a
  filtered subset (BPF on daemonlogger, flower filters on tc).
* If the VXLAN-over-WARP data plane proves too lossy for your traffic volume, a hybrid
  is legitimate: keep Cloudflare for management/DNS/Access, and run a dedicated
  WireGuard point-to-point just for the sensor feed.

# How it works

Ethernet traffic on the monitored interface is copied (tc mirred or daemonlogger) into
a VXLAN interface, which encapsulates each layer-2 frame inside a UDP packet addressed
to the IDS server's private IP. WARP routes that UDP over Cloudflare's edge to the
`cloudflared` tunnel, which delivers it into the server's network. The server's VXLAN
interface decapsulates the frames, and Security Onion sniffs them exactly as it
sniffed `br0` in the original design.

Management access (web UI, SSH) and name resolution (`*.internal`) ride the same
tunnel, gated by Zero Trust identity and device policies, with no inbound ports open
anywhere.

# Comparison with the original OpenVPN design

| | Original (OpenVPN) | Updated (Cloudflare) |
|---|---|---|
| Inbound ports on IDS | 22, 1194 open to Internet | none |
| Trust model | Static TLS key + self-run CA | Identity (SSO/OTP), device enrollment, posture |
| Client onboarding | Generate certs, zip, scp, unzip | `warp-cli registration new --org` |
| L2 frame transport | tap0 → br0 bridge | VXLAN over WARP/tunnel L3 path |
| Server address | Hardcoded public IP | `ids.yourteam.internal` (never on public DNS) |
| DNS for clients | `push "dhcp-option DNS 8.8.8.8"` | Gateway resolver + Internal DNS / resolver policies |
| Revoking a client | Rebuild CRL, restart OpenVPN | Revoke device/user in dashboard, instant |
| Failure of transport software | You patch OpenVPN/EasyRSA | Cloudflare runs the edge; you patch cloudflared/warp |


# Security Onion Updated for Zero Trust (Cloudflare)

> [!info] About this repository
> This repository is based on a fork of
> [2020-ubuntu-securityonion-openvpn](https://github.com/CAshad0w/2020-ubuntu-securityonion-openvpn),
> which **is no longer listed under the original owner's (@charlesreid1) GitHub page**. The original
> guide documented a cloud Security Onion IDS sensor fed by monitored hosts over an
> OpenVPN layer-2 tap bridge (Ubuntu 16.04 era). Since that upstream is no longer
> available to branch from or contribute back to, this repo stands on its own and
> carries the same idea forward with **Cloudflare Tunnel (cloudflared), WARP, and
> Cloudflare Internal DNS (`.internal`)** replacing the original OpenVPN-based design.
>
> Callout blocks below use the `> [!type]` syntax, which renders natively in **both**
> Obsidian and GitHub.

The original repo was extremely helpful with troubleshooting VPN establishment for SecOnion but didn't 
quite fit my use case. I wanted a way to update the instructions for anyone else looking at using Cloudflare
along with a way for others to contribute any findings that they may have as this would not be limited to SO. 

This guide has been updated for running a Security Onion IDS sensor in the cloud that receives a copy
of all traffic from monitored machines — with Cloudflare Zero Trust components
replacing OpenVPN end to end.

# License

This guide is original content (no text, configuration, or diagrams carried over from
the original OpenVPN-based repository — see the attribution note above) and is licensed
under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). See [LICENSE](LICENSE).
