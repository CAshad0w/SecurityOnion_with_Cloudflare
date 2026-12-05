# Security Onion over Cloudflare Zero Trust

Experimental lightweight remote network monitoring, modernizing the original OpenVPN design. One Linux laptop, an authorized TAP/SPAN, and an existing Security Onion server. No additional collector hardware required for the default profile.

```
TAP/SPAN -> laptop capture Ethernet (no IP)
         -> tc ingress mirror -> VXLAN -> Cloudflare private transport
         -> Security Onion host: so-vxlan -> monitoring stack
Laptop Wi-Fi or USB Ethernet: management and transport uplink
```

**Experimental:** direct Security Onion integration and Cloudflare transport require live validation. See [portable deployment](docs/portable.md) first. The [isolated collector](docs/deployment.md) remains optional. Use [validation](docs/validation.md) before enabling at boot. Never expose VXLAN publicly.

Install with sudo bash scripts/install.sh; configure /etc/so-mirror.conf (root:root 0600) using config/so-mirror.example.conf. Start receiver before sender. Cloudflare provisioning is manual.

The [original guide](docs/legacy-guide.md) is preserved. Based on [2020-ubuntu-securityonion-openvpn](https://github.com/CAshad0w/2020-ubuntu-securityonion-openvpn), originally by charlesreid1. Existing CC BY 4.0 license retained.
