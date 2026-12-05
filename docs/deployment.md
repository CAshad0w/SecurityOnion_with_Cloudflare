# Deployment and security

Use dedicated Linux sender and collector hosts. The sender capture NIC must be connected to an authorized receive-only TAP/SPAN; the collector output NIC must connect only to the sensor's dedicated monitoring NIC. Neither interface may carry management traffic, IP addresses or bridge membership. Disable IPv6 autoconfiguration on these dedicated interfaces using your OS network manager. Configure interfaces persistently before starting the service.

Install iproute2, Python 3 and systemd. Use the example configuration on each host; swap LOCAL_IP and PEER_IP on the collector, set ROLE=collector and set OUTPUT_IF. Use a dedicated VNI. The transport interface must have the configured local IPv4 and a route to the peer. The scripts do not provision Cloudflare or alter firewall rules.

## Cloudflare

Establish Mesh connectivity following https://developers.cloudflare.com/mesh/ . Alternatively evaluate private Tunnel routing with UDP proxying enabled. Do not assume proxy source addresses or VXLAN compatibility: capture outer traffic and verify actual addresses. Restrict UDP 4789 to the authenticated sender and intended collector with Cloudflare network policies and host firewall rules. Do not publish UDP 4789 publicly. VXLAN itself provides neither authentication nor encryption. VNI is not a security boundary. A proxy that changes source addresses may require a different configuration; do not weaken policy to make it work.

Keep analyst management access separate via private routing or Access with verified origin TLS. Use Security Onion's supported installation and monitoring interface configuration: https://docs.securityonion.net/ . No changes to its managed firewall or OS are automated.

## Operational limitations

One sender per collector is the initial scope. No endpoint self-mirroring, automatic recovery, bandwidth shaping or per-source loss measurement yet. Configure MTU based on measured underlay limits; never assume lowering VXLAN MTU truncates frames. Capture only authorized traffic; apply retention and privacy controls. Avoid production until all validation gates pass.
