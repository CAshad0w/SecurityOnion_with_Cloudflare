# Security Onion over Cloudflare Zero Trust

Experimental lightweight remote network monitoring, modernizing the original OpenVPN design. One Linux laptop, an authorized TAP/SPAN, and an existing Security Onion server. No additional collector hardware required for the default profile.

## Architecture

![Portable network topology and packet encapsulation](docs/architecture.svg)

The laptop receives copied frames on its dedicated Ethernet adapter and sends VXLAN datagrams through Cloudflare using its Wi-Fi or USB Ethernet uplink. The existing Security Onion host terminates VXLAN; monitoring interface integration remains unverified.

The original production packet is not redirected through the laptop. Only its mirrored copy is forwarded. VXLAN provides Ethernet encapsulation, not encryption or authentication; those protections depend on the authorized private transport and endpoint policies. Frame fidelity (including VLAN tags), MTU and packet loss must be tested. If the SPAN includes the uplink, exclude transport traffic at the capture source or use an independent uplink to avoid recursion.


**Experimental:** direct Security Onion integration and Cloudflare transport require live validation. See [portable deployment](docs/portable.md) first. The [isolated collector](docs/deployment.md) remains optional. Use [validation](docs/validation.md) before enabling at boot. Never expose VXLAN publicly.

Install with sudo bash scripts/install.sh; configure /etc/so-mirror.conf (root:root 0600) using config/so-mirror.example.conf. Start receiver before sender. Cloudflare provisioning is manual.

The [original guide](docs/legacy-guide.md) is preserved. Based on [2020-ubuntu-securityonion-openvpn](https://github.com/CAshad0w/2020-ubuntu-securityonion-openvpn), originally by charlesreid1. Existing CC BY 4.0 license retained.
