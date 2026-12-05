# Security Onion over Cloudflare Zero Trust

Experimental remote Ethernet mirroring for Security Onion, Zeek and Suricata using Linux VXLAN over a private routed transport.

**Status: draft reference implementation.** Cloudflare and Security Onion end-to-end compatibility is not yet verified. Do not deploy on production networks before validation.

## Architecture

```
Authorized TAP/SPAN -> Linux sender (dedicated capture NIC)
                      -> VXLAN UDP over private routed network
                      -> Linux collector -> dedicated sensor NIC
                      -> Security Onion
Analyst -> Cloudflare Access/private routing -> management NIC
```

Use Cloudflare Mesh or a validated WARP/private Tunnel UDP path. Keep capture and transport interfaces separate. No public VXLAN listener or public management ports are required. The collector must not forward captured traffic into production networks.

## Quick start

1. Read [deployment and security requirements](docs/deployment.md).
2. Establish private connectivity independently of this project.
3. Copy the example configuration to /etc/so-mirror.conf on each dedicated Linux host, edit it, and protect it with root ownership and mode 0600.
4. Run `sudo bash scripts/install.sh` from the repository on each host.
5. Start the collector first, then the sender with `sudo systemctl start so-mirror`.
6. Run the [validation checklist](docs/validation.md) before enabling at boot with `sudo systemctl enable so-mirror`.

Initial scope: IPv4 underlay, one dedicated receive-only TAP/SPAN capture interface per sender, one point-to-point VXLAN feed per collector. Endpoint self-mirroring, shared collectors and automatic Cloudflare provisioning are deferred until tested.

## History and license

The [original experimental guide](docs/legacy-guide.md) is preserved for reference, not deployment. This project builds on the concept documented in [2020-ubuntu-securityonion-openvpn](https://github.com/CAshad0w/2020-ubuntu-securityonion-openvpn), originally by charlesreid1. Existing CC BY 4.0 license retained; separate software licensing remains a maintainer decision.
