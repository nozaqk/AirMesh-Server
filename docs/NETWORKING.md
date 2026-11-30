# AirMesh Three-Mode Networking Architecture

Local AirMesh operation **never requires Internet access or external cloud services**.

---

## Mode 1: Direct Computer-Hosted Wi-Fi Hotspot (`AIRMESH_NETWORK_MODE=hotspot`)

- **Capability detection first:** `src/network/hotspotManager.js` probes hardware, driver, OS tools, and permissions before offering hotspot activation. It never claims hotspot support on incapable hardware.
- **Platform adapters:**
  - **Linux:** Probes NetworkManager (`nmcli`) + `iw list` for Wi-Fi adapter `AP` mode support. Generates high-entropy WPA2/WPA3 passphrases and handles Polkit permission errors cleanly without requiring the entire Server process to run as `root`.
  - **Windows:** Probes WinRT `NetworkOperatorTetheringManager` and `netsh wlan show drivers` (`Hosted network supported`), providing clear guidance when an active connection profile or elevation is required.
  - **macOS:** Accurately reports that macOS does not offer an unprivileged programmatic third-party WPA2/WPA3 AP creation API and provides clear fallback instructions (Mode 2 LAN or macOS System Settings -> Sharing -> Internet Sharing).

## Mode 2: Existing Wi-Fi Router or Ethernet LAN (`AIRMESH_NETWORK_MODE=lan`)

- The Server binds on the local machine and enumerates active private LAN IPv4/IPv6 interfaces (`src/network/interfaceMonitor.js`), warning clearly if a public IPv4 interface is exposed on `0.0.0.0`.
- **Link-local discovery:** `src/network/discoveryService.js` publishes `_airmesh-server._tcp` (canonical) and `_http._tcp` (compatibility) with TXT fields containing `serverId`, `api=v1`, `version`, `tls`, and `mode`.
- Manual IP connection (`http(s)://<LAN-IP>:8787`) works identically when routers block multicast/mDNS.

## Mode 3: Multiple Locations via VPN / Private Network Links (`AIRMESH_NETWORK_MODE=vpn`)

- Supports WireGuard, Tailscale/Headscale, OpenVPN, ZeroTier, and private point-to-point links via persisted `vpn_profiles` (`src/network/vpnProfileManager.js`).
- mDNS is automatically disabled in `vpn` mode because multicast does not reliably traverse routed VPNs.
- **Trusted Server Identity & TLS Pinning:** `GET /api/v1/server/trust-bundle` and the Desktop Dashboard emit a secret-free `airmesh-server-profile-v1` bootstrap payload containing `serverId`, `endpointUrl`, `tlsRequired`, and `tlsCertFingerprint256` (X.509 SHA-256) so Android clients verify and pin the exact remote Server identity.
- **Never** forward port `8787` directly to the public Internet or expose the local administration IPC over TCP.

---

## Troubleshooting: the phone says "Obtaining IP address" and never connects

The access point and the address server are two different things. AirMesh broadcasting the
network means the Wi-Fi part worked. A phone that authenticates and then waits forever for an
address means nothing answered its DHCP request.

On Windows, `packaging/windows/diagnose-hotspot.ps1` runs automatically after the hotspot starts
and reports the cause in the **Network & Hotspot** screen. It detects the three causes below and
never changes firewall rules or removes anything from the PC.

### 1. Internet Connection Sharing is enabled (most common)

When ICS is on for any adapter, Windows gives that adapter `192.168.137.1` and Windows Mobile
Hotspot's own address server never starts. Every phone then hangs on "Obtaining IP address".

- Open **Control Panel → Network and Internet → Network Connections**.
- Right-click each adapter (Ethernet, Wi-Fi) → **Properties** → **Sharing** tab.
- Clear **both** checkboxes, especially *"Allow other network users to connect through this
  computer's Internet connection"*.
- Restart the AirMesh hotspot.

This is Microsoft's documented behaviour: ICS and Mobile Hotspot cannot share the same address.

### 2. A third-party firewall is blocking DHCP

Bitdefender, Avast, ESET, Kaspersky and similar products block DHCP on the hotspot's virtual
adapter (`Local Area Connection* N`) by default.

- In the firewall's settings, find the network adapter list.
- Set `Local Area Connection*` (the Wi-Fi Direct virtual adapter) to **Allow**, not *Automatic*.
- Restart the hotspot.

### 3. A VPN kill switch is capturing the traffic

VPN clients with a kill switch route the hotspot's DHCP traffic into the tunnel.

- Disconnect the VPN, or turn off its kill switch, while using the AirMesh hotspot.

### If it still fails

Set a static IP on the phone instead of relying on DHCP. When the hotspot is on, the PC is always
`192.168.137.1`. On the phone's Wi-Fi settings for the `AirMesh` network, choose **Static**:

| Field | Value |
| --- | --- |
| IP address | `192.168.137.50` (any value from .2 to .254) |
| Gateway | `192.168.137.1` |
| Prefix length | `24` (`255.255.255.0`) |
| DNS | `192.168.137.1` |

Then open `http://192.168.137.1:8787` in the phone's browser. Internet access is not required for
AirMesh; this address only needs to reach the PC.
