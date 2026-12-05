# Validation gates

Status: not executed in a live environment.

- Confirm dedicated interfaces and route, and no public listener exposure.
- Start collector then sender. Inspect journalctl -u so-mirror and sudo /usr/local/libexec/so-mirror status on both.
- Generate authorized identifiable test frames on the monitored network. Compare sender and collector PCAPs byte-for-byte (account for capture offloads and timestamps).
- Test 64-byte through full-size Ethernet frames, VLAN tags, IPv4/IPv6 payloads and sustained traffic. Measure loss, CPU and bandwidth; document MTU and offload settings.
- Verify no transport frames enter the capture NIC and no mirrored traffic reaches production networks.
- Verify unauthorized peers cannot inject packets.
- Confirm Security Onion sees Zeek events, Suricata test alerts and PCAP where enabled.
- Disconnect transport and verify operators can distinguish outage from quiet traffic. Counters alone cannot establish end-to-end delivery.
- Stop/restart and reboot; verify cleanup and no unrelated qdisc changes.
- Test uninstall and document exact OS, kernel, Cloudflare and Security Onion versions.

Do not claim production readiness until results are recorded. Local namespace tests do not validate Cloudflare or Security Onion.
