# AirMesh Server - start the Windows Wi-Fi hotspot on demand.
#
# Windows exposes Wi-Fi AP hosting only through the WinRT tethering API. Windows 11 also
# exposes the Mobile Hotspot feature, but that UI requires the user to enable it by hand
# first. AirMesh starts the same subsystem itself, so the operator never has to touch
# Windows Settings or enable anything on the PC beforehand.
#
# Notes on the WinRT contract that matter here:
#   * GetInternetConnectionProfile() returns $null whenever the PC is offline (LAN-only).
#     Tethering capability must therefore be read from the adapter profile, not from the
#     Internet connection profile, or an offline-but-capable Wi-Fi card looks unsupported.
#   * ConfigureAccessPointAsync() is what sets the SSID and passphrase.
#   * StartTetheringAsync() actually turns the access point on.
#
# Usage:  start-hotspot.ps1 -Ssid AirMesh-Local -Passphrase <secret> [-Json]

param(
    [Parameter(Mandatory = $true)][string]$Ssid,
    [Parameter(Mandatory = $false)][string]$Passphrase = "",
    [switch]$Json
)

$ErrorActionPreference = "Stop"

function Write-Result {
    param([bool]$Ok, [string]$Message, [string]$Detail = "")

    if ($Json) {
        $payload = [ordered]@{
            ok     = $Ok
            ssid   = $Ssid
            detail = $Detail
            error  = if ($Ok) { $null } else { $Message }
        }
        [Console]::Out.WriteLine(($payload | ConvertTo-Json -Compress))
    }
    elseif ($Ok) {
        Write-Output "OK: $Message"
    }
    else {
        Write-Output ("ERROR: " + $Message)
    }

    if (-not $Ok) { exit 1 }
    exit 0
}

try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime | Out-Null

    # Load the WinRT projections. Without these the type literals below do not resolve.
    [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime] | Out-Null
    [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime] | Out-Null
    [Windows.Networking.NetworkOperators.NetworkOperatorTetheringAccessPointConfiguration, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime] | Out-Null

    # Generic WinRT async awaiter: PowerShell cannot await IAsyncOperation<T> directly.
    $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq "AsTask" -and
            $_.GetParameters().Count -eq 1 -and
            $_.GetParameters()[0].ParameterType.Name -eq "IAsyncOperation``1"
        })[0]

    function Await-Operation {
        param($Operation, [Type]$ResultType)
        $asTask = $asTaskGeneric.MakeGenericMethod($ResultType)
        $task = $asTask.Invoke($null, @($Operation))
        $task.Wait(-1) | Out-Null
        $task.Result
    }

    function Await-Action {
        param($Action)
        $task = [System.WindowsRuntimeSystemExtensions]::AsTask($Action)
        $task.Wait(-1) | Out-Null
    }

    # Enumerate every connection profile: Wi-Fi adapters appear whether or not the PC has
    # an Internet connection, which is exactly the offline LAN case AirMesh runs in.
    $profiles = [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()
    $capability = $null
    $usedProfile = $null

    foreach ($profile in $profiles) {
        $adapters = @($profile.NetworkAdapter)
        foreach ($adapter in $adapters) {
            if ($null -eq $adapter) { continue }
            # IanaInterfaceType 71 = IEEE 802.11 wireless
            if ($adapter.IanaInterfaceType -ne 71) { continue }
            try {
                $c = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::GetTetheringCapabilityFromConnectionProfile($profile)
                if ($null -ne $c -and ($c.ToString() -eq "Enabled" -or $c.ToString() -eq "Allowed")) {
                    $capability = $c
                    $usedProfile = $profile
                    break
                }
                if ($null -eq $capability) {
                    $capability = $c
                    $usedProfile = $profile
                }
            }
            catch {
                continue
            }
        }
        if ($null -ne $usedProfile -and $capability -ne $null -and $capability.ToString() -eq "Enabled") { break }
    }

    if ($null -eq $usedProfile) {
        Write-Result $false "No wireless adapter with tethering support was found on this PC."
    }

    $capText = if ($null -eq $capability) { "Unavailable" } else { $capability.ToString() }
    if ($capText -eq "DisabledByPolicy") {
        Write-Result $false "Mobile hotspot is disabled by group policy on this PC."
    }

    $manager = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($usedProfile)
    if ($null -eq $manager) {
        Write-Result $false "Windows refused to create a tethering manager for this adapter."
    }

    $config = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringAccessPointConfiguration]::new()
    $config.Ssid = $Ssid
    if ($Passphrase.Length -ge 8) {
        $config.Passphrase = $Passphrase
    }

    Await-Action ($manager.ConfigureAccessPointAsync($config))

    $state = Await-Operation ($manager.StartTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])

    if ($null -ne $state -and $state.Status.ToString() -ne "Success") {
        $reason = $state.AdditionalErrorMessage
        if ([string]::IsNullOrWhiteSpace($reason)) { $reason = $state.Status.ToString() }
        Write-Result $false ("Windows could not start the hotspot: " + $reason)
    }

    Write-Result $true ("Hotspot '" + $Ssid + "' is broadcasting. Capability: " + $capText)
}
catch {
    $message = $_.Exception.Message
    if ($_.Exception.InnerException) { $message = $_.Exception.InnerException.Message }
    if ($message -match "Access is denied|0x80070005") {
        $message = "Windows denied the request. Approve the administrator prompt, then try again."
    }
    Write-Result $false ("Hotspot start failed: " + $message)
}
