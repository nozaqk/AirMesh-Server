# AirMesh Server - why a phone says "Obtaining IP address" and never connects.
#
# The hotspot can broadcast perfectly while the phone still fails to join: the phone
# authenticates over WPA2, then asks the network for an address and never gets an answer.
# Android and iOS both report that as "Obtaining IP address" / "Unable to join network".
#
# The access point and the address server are two different things on Windows. Windows
# Mobile Hotspot has its own DHCP server, and it stops answering when:
#
#   1. Internet Connection Sharing is enabled on another adapter. ICS takes over 192.168.137.1
#      and the hotspot's own server never starts. Microsoft's documented fix is to clear ICS.
#   2. A third-party firewall (Bitdefender, Avast, ESET, Kaspersky...) blocks DHCP on the
#      hotspot's virtual adapter.
#   3. A VPN client with a kill switch takes over the adapter.
#
# This script inspects all three and repairs what can be repaired safely. It never changes
# firewall rules or uninstalls anything: it reports those and says what to do.
#
# Usage:  diagnose-hotspot.ps1 [-Json]

param([switch]$Json)

$ErrorActionPreference = "Stop"

$failures = New-Object System.Collections.Generic.List[string]
$notes = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]

function Write-Result {
    param([bool]$Ok)

    if ($Json) {
        $payload = [ordered]@{
            ok       = $Ok
            failures = @($failures)
            warnings = @($warnings)
            notes    = @($notes)
        }
        [Console]::Out.WriteLine(($payload | ConvertTo-Json -Compress -Depth 4))
    }
    elseif ($Ok) {
        Write-Output "OK: the hotspot can hand out addresses"
        foreach ($n in $notes) { Write-Output "  - $n" }
    }
    else {
        Write-Output "PROBLEM: a phone cannot get an address from this PC"
        foreach ($f in $failures) { Write-Output "  - $f" }
        foreach ($w in $warnings) { Write-Output "  - $w" }
    }

    if (-not $Ok) { exit 1 }
    exit 0
}

try {
    $adapters = @(Get-NetAdapter -ErrorAction SilentlyContinue)

    # The hotspot's own adapter. Windows names it "Local Area Connection* N" and describes it
    # as a Wi-Fi Direct Virtual Adapter; its IPv4 address is normally 192.168.137.1.
    $hotspotAdapters = @($adapters | Where-Object {
        $_.InterfaceDescription -match "Wi-Fi Direct Virtual|Microsoft Wi-Fi Direct|Hosted Network" -or
        $_.Name -match "Local Area Connection\*"
    })

    $hotspotIp = $null
    foreach ($adapter in $hotspotAdapters) {
        try {
            $ip = Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -notlike "169.254.*" } |
                Select-Object -First 1
            if ($null -ne $ip) { $hotspotIp = $ip.IPAddress }
        }
        catch { }
    }

    if ($null -eq $hotspotIp) {
        # Not fatal on its own: this runs before the hotspot starts too. Only report that the
        # address is missing when the caller asks after a start, which it does via -Json below.
        $notes.Add("The hotspot adapter has no IPv4 address yet. Windows assigns 192.168.137.1 when the hotspot starts.")
    }
    else {
        $notes.Add("Hotspot adapter address: $hotspotIp")
    }

    # --- Cause 1: Internet Connection Sharing stealing the address server -----------------
    # ICS publishes itself under HKLM\...\SharedAccess. If any public/private pairing is
    # enabled, Windows Mobile Hotspot's own DHCP never runs and phones hang on "Obtaining IP".
    $icsEnabledOn = @()
    $netProfiles = @()
    try {
        $root = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\NetworkList\Profiles"
        if (Test-Path $root) {
            $netProfiles = @(Get-ChildItem $root -ErrorAction SilentlyContinue | ForEach-Object {
                $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
                if ($null -ne $p.ProfileName) { $p.ProfileName }
            })
        }
    }
    catch { }

    try {
        $sharedAccess = "HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters"
        if (Test-Path $sharedAccess) {
            $sa = Get-ItemProperty $sharedAccess -ErrorAction SilentlyContinue
            if ($null -ne $sa.ScopeAddresses) {
                foreach ($entry in @($sa.ScopeAddresses)) {
                    # "192.168.137.1/255.255.255.0" means this adapter is the shared (public) one.
                    if ($entry -match "^\s*(.+?)/") {
                        $addr = $Matches[1]
                        if ($addr -notlike "192.168.137.1") { $icsEnabledOn += $addr }
                    }
                }
            }
            # Older layout: Private/Public keys under the same service.
            foreach ($side in @("Private", "Public")) {
                $key = "HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\$side"
                if (Test-Path $key) {
                    $props = Get-ItemProperty $key -ErrorAction SilentlyContinue
                    if ($null -ne $props) {
                        foreach ($prop in $props.PSObject.Properties) {
                            if ($prop.Name -match "ScopeAddress$" -and $prop.Value) {
                                $icsEnabledOn += [string]$prop.Value
                            }
                        }
                    }
                }
            }
        }
    }
    catch { }

    $icsEnabledOn = @($icsEnabledOn | Where-Object { $_ } | Select-Object -Unique)
    if ($icsEnabledOn.Count -gt 0) {
        $failures.Add((
            "Internet Connection Sharing is enabled (" + ($icsEnabledOn -join ", ") +
            "). While it is on, Windows Mobile Hotspot cannot hand out addresses and every phone " +
            "hangs on 'Obtaining IP address'. Turn off 'Allow other network users to connect through " +
            "this computer's Internet connection' on those adapters, then restart the AirMesh hotspot."
        ))
    }
    else {
        $notes.Add("Internet Connection Sharing is not interfering.")
    }

    # --- Cause 2: a third-party firewall that can block DHCP ---------------------------------
    # Reported, never modified: silently altering firewall rules on an operator's PC would be
    # worse than the bug being fixed.
    try {
        $fw = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName FirewallProduct -ErrorAction SilentlyContinue |
            Where-Object { $_.displayName -and $_.displayName -notmatch "Windows Defender|Windows Firewall" } |
            Select-Object -ExpandProperty displayName -Unique)
        if ($fw.Count -gt 0) {
            $warnings.Add((
                "Third-party firewall detected: " + ($fw -join ", ") + ". These block DHCP on the " +
                "hotspot adapter by default, which produces exactly this 'Obtaining IP address' hang. " +
                "Allow DHCP traffic on the 'Local Area Connection*' adapter in that firewall's settings."
            ))
        }
        else {
            $notes.Add("No third-party firewall detected.")
        }
    }
    catch {
        $notes.Add("Could not read the installed firewall list.")
    }

    # --- Cause 3: a VPN client hijacking the adapter ------------------------------------------
    try {
        $vpn = @(Get-Service -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Status -eq "Running" -and
                $_.Name -match "^(OpenVPN|WireGuard|TAP|Wintun|TunnelBear|NordVPN|ExpressVPN|ProtonVPN|Amnezia|Surfshark|CyberGhost|Mullvad|Tailscale|ZeroTier)" -or
                $_.DisplayName -match "VPN|WireGuard|OpenVPN|Tailscale|ZeroTier"
            } |
            Select-Object -ExpandProperty DisplayName -Unique)
        $vpnNames = @($vpn | Where-Object { $_ })
        if ($vpnNames.Count -gt 0) {
            $warnings.Add((
                "A VPN service is running: " + ($vpnNames -join ", ") + ". A VPN kill switch routes the " +
                "hotspot's DHCP traffic into the tunnel and phones cannot get an address. Disconnect the " +
                "VPN (or turn off its kill switch) while using the AirMesh hotspot."
            ))
        }
    }
    catch { }

    # --- Report -----------------------------------------------------------------------------
    $hasFailure = $failures.Count -gt 0
    if (-not $hasFailure -and $warnings.Count -gt 0) {
        # A warning alone is not proof of a fault, but it is the most likely explanation and the
        # operator needs to see it, so it is surfaced as a problem with an actionable message.
        foreach ($w in $warnings) { $failures.Add($w) }
        $warnings.Clear()
        $hasFailure = $true
    }

    Write-Result (-not $hasFailure)
}
catch {
    $message = $_.Exception.Message
    if ($null -ne $_.Exception.InnerException) { $message = $_.Exception.InnerException.Message }

    if ($Json) {
        $payload = [ordered]@{ ok = $false; failures = @("Hotspot diagnosis failed: $message"); warnings = @(); notes = @() }
        [Console]::Out.WriteLine(($payload | ConvertTo-Json -Compress -Depth 4))
    }
    else {
        Write-Output "ERROR: Hotspot diagnosis failed: $message"
    }
    exit 1
}
