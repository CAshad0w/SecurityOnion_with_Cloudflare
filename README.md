# Security Onion over Cloudflare Zero Trust

Experimental lightweight remote network monitoring, modernizing the original OpenVPN design. One Linux laptop, an authorized TAP/SPAN, and an existing Security Onion server. No additional collector hardware required for the default profile.

## Architecture

```mermaid
flowchart TD
  subgraph SITE["Remote monitored site"]
    NET["Production network"] --> SW["Authorized switch SPAN / TAP"]
    subgraph LAP["Single Linux laptop"]
      CAP["Physical Ethernet capture NIC<br/>Unnumbered, promiscuous"]
      TC["Linux tc ingress mirror"]
      VX["so-vxlan<br/>VNI 101 · UDP 4789"]
      WARP["Cloudflare private transport interface"]
      UP["Physical uplink<br/>Wi-Fi or USB Ethernet"]
      MG["Laptop management traffic"]
      CAP --> TC --> VX --> WARP --> UP
      MG -.-> UP
    end
    SW -->|"Copied Ethernet frames"| CAP
  end
  UP -->|"Encrypted Cloudflare transport"| CF["Cloudflare Zero Trust<br/>Authorized private IPv4 routing"]
  subgraph IDS["Existing Security Onion host"]
    RX["Private transport endpoint / interface"]
    DV["so-vxlan<br/>Kernel VXLAN decapsulation"]
    MON["Security Onion monitoring interface<br/>Integration pending validation"]
    Z["Zeek"]
    S["Suricata"]
    P["Packet capture"]
    RX -->|"VXLAN UDP 4789"| DV
    DV -.->|"Original Ethernet frames"| MON
    MON --> Z
    MON --> S
    MON --> P
  end
  CF --> RX
  classDef pending fill:#fff3cd,stroke:#a16207,color:#422006
  class MON pending
```

Solid arrows describe the intended packet path; the dashed receiver-to-monitor connection is not yet validated. The laptop management path is shown separately and shares the physical uplink. Cloudflare connectivity itself must also be validated. No additional physical collector is required by the default design.

### How packets travel

```mermaid
flowchart TD
  A["Original Ethernet frame<br/>MAC header + payload (optional VLAN tag)"]
  B["VXLAN datagram<br/>Outer IPv4 + UDP + VXLAN + original frame"]
  C["Cloudflare encrypted transport<br/>Carries routed VXLAN datagram"]
  D["Received VXLAN datagram<br/>After Cloudflare transport termination"]
  E["Decapsulated Ethernet frame<br/>Linux so-vxlan interface"]
  F["Security Onion capture<br/>Interface integration pending"]
  A -->|"tc copies; VXLAN encapsulates"| B
  B -->|"Private routing"| C
  C -->|"Transport termination"| D
  D -->|"Kernel removes VXLAN headers"| E
  E -.-> F
```

The original production packet is not redirected through the laptop. Only its mirrored copy is forwarded. VXLAN provides Ethernet encapsulation, not encryption or authentication; those protections depend on the authorized private transport and endpoint policies. Frame fidelity (including VLAN tags), MTU and packet loss must be tested. If the SPAN includes the uplink, exclude transport traffic at the capture source or use an independent uplink to avoid recursion.


**Experimental:** direct Security Onion integration and Cloudflare transport require live validation. See [portable deployment](docs/portable.md) first. The [isolated collector](docs/deployment.md) remains optional. Use [validation](docs/validation.md) before enabling at boot. Never expose VXLAN publicly.

Install with sudo bash scripts/install.sh; configure /etc/so-mirror.conf (root:root 0600) using config/so-mirror.example.conf. Start receiver before sender. Cloudflare provisioning is manual.

The [original guide](docs/legacy-guide.md) is preserved. Based on [2020-ubuntu-securityonion-openvpn](https://github.com/CAshad0w/2020-ubuntu-securityonion-openvpn), originally by charlesreid1. Existing CC BY 4.0 license retained.
