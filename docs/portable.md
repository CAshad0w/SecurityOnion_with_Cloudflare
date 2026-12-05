# Portable deployment (experimental)

Use an authorized TAP/SPAN on a dedicated Ethernet capture NIC, with no IP or default route. Wi-Fi or USB Ethernet provides management and Cloudflare connectivity. Disable automatic addressing on the capture NIC using the host network manager. Do not mirror the uplink. If the SPAN includes the uplink traffic itself, exclude the transport flows at the switch or use an independent uplink; physical separation alone cannot prevent recursion in that topology.

Enroll both endpoints and establish authorized private IPv4 UDP connectivity. Verify actual route and source addresses; Cloudflare proxy/NAT behavior may prevent native VXLAN peering. Restrict UDP 4789 to the authorized peer using host and Cloudflare policy. Do not open public ports.

Install the common script on both hosts. On laptop use ROLE=sender; on Security Onion host use ROLE=receiver, reverse LOCAL_IP and PEER_IP and use the actual transport interface. Start receiver first. The receiver creates so-vxlan with no configured IP and does not change Security Onion-managed settings. Check tcpdump -eni so-vxlan before attempting IDS integration.

## Security Onion integration

For ISO installs, investigate selecting so-vxlan during setup or adding it to the monitoring bond using so-monitor-add only if the interface type is accepted. Do not assume virtual interface support. Cloud images do not use bond0: https://docs.securityonion.net/en/3/main/so-monitor-add/ . AWS documentation describes native VXLAN decoding by Zeek: https://docs.securityonion.net/en/3/dev/cloud-amazon/ . This does not prove WARP interface compatibility or Suricata/PCAP fidelity. Test native decoding separately; do not designate the management NIC as a monitor interface. If direct capture fails, use a virtual Ethernet pair or co-located VM as a future fallback, or the existing isolated collector profile. No automated changes to Salt or NetworkManager on the IDS.

Validate original frame bytes, VLAN tags, MTU, packet loss, recursion, reboot and reconnect, Zeek logs, Suricata alerts and PCAP retrieval. Stop before modifying interfaces. The script leaves clsact and capture promiscuous mode in place; restore host settings manually if needed. Automatic recovery and bandwidth limiting are not implemented. No live tests yet.
