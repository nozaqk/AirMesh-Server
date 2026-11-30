# AirMesh Server - start the Windows Wi-Fi hotspot on demand.
#
# Windows exposes Wi-Fi AP hosting only through the WinRT tethering API. AirMesh starts it
# itself so the operator never has to open Windows Settings or enable Mobile Hotspot first.
#
# Windows PowerShell 5.1 cannot reliably bind the WinRT async bridge. Calling
# [System.WindowsRuntimeSystemExtensions]::AsTask($action) threw this in the field:
#
#     Hotspot start failed: Cannot find an overload for "AsTask" and the argument count: "1".
#
# So no AsTask overload is ever called through the normal method binder here. Each wait tries
# several strategies in order and only reports failure when all of them fail:
#
#   1. Poll the WinRT async info (Status/GetResults). Needs no conversion at all.
#   2. Close the generic AsTask overload by reflection.
#   3. Fall back to the CancellationToken AsTask overload by reflection.
#
# Also: GetInternetConnectionProfile() returns $null whenever the PC is offline, which is the
# normal case for AirMesh, so hosting capability is read from the Wi-Fi profile itself.
#
# Usage:  start-hotspot.ps1 -Ssid AirMesh-Local [-Passphrase <secret>] [-Json]

param(
    [Parameter(Mandatory = $true)][string]$Ssid,
    [Parameter(Mandatory = $false)][string]$Passphrase = "",
    [switch]$Json,
    [switch]$SelfTest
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
    elseif ($Ok) { Write-Output "OK: $Message" }
    else { Write-Output ("ERROR: " + $Message) }

    if (-not $Ok) { exit 1 }
    exit 0
}

# Tethering enums surface as strings or enum values depending on the projection. Never throw.
function Get-StateName {
    param($Value)
    if ($null -eq $Value) { return "" }
    try { return [string]$Value } catch { return "" }
}

# --- WinRT async plumbing ----------------------------------------------------------------
# Every helper below is deliberately defensive: a strategy either works or is skipped. Only
# the top-level catch reports an error, so one unusual Windows build cannot black out the rest.

function Get-AsyncStatus {
    param($Operation)

    # Plain property read works on a normal WinRT projection.
    try { return [string]$Operation.Status } catch { }

    # Otherwise read Status off the projected interface.
    try {
        $prop = $Operation.GetType().GetInterfaces() |
            ForEach-Object { $_.GetProperty("Status") } |
            Where-Object { $null -ne $_ } |
            Select-Object -First 1
        if ($null -ne $prop) { return [string]$prop.GetValue($Operation, $null) }
    }
    catch { }

    return ""
}

# Reads the completed result. Deliberately unguarded: if this fails, the WinRT error is the
# real diagnosis and must reach the operator instead of being masked by a fallback.
function Get-AsyncResults {
    param($Operation)
    return $Operation.GetResults()
}

function Get-AsyncErrorCode {
    param($Operation)

    try {
        $code = $Operation.ErrorCode
        if ($null -ne $code) { return ("0x{0:X8}" -f $code.HResult) }
    }
    catch { }

    return ""
}

# Polls until the async object stops reporting Started. Throws on Error/Canceled/timeout so
# callers never treat a failed setup as a success.
function Wait-Async {
    param($Operation, [int]$TimeoutMs = 40000)

    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $status = Get-AsyncStatus $Operation

    while ($clock.ElapsedMilliseconds -lt $TimeoutMs) {
        $current = Get-AsyncStatus $Operation
        if ($current) { $status = $current }
        if ($status -and $status -ne "Started") { break }
        Start-Sleep -Milliseconds 100
    }

    if (-not $status) { throw "The WinRT async status is not readable on this Windows build." }
    if ($status -eq "Started") { throw "Windows did not finish the Wi-Fi request in time." }
    if ($status -eq "Error" -or $status -eq "Canceled") {
        $code = Get-AsyncErrorCode $Operation
        if ($code -eq "0x80070005") { throw "Windows denied the request. Approve the administrator prompt, then try again." }
        if (-not $code) { throw ("Windows reported the Wi-Fi request as " + $status + ".") }
        throw ("Windows reported the Wi-Fi request as " + $status + " (" + $code + ").")
    }

    return $status
}

# Generic AsTask overloads, located once and closed over a result type on demand.
function Find-AsTask {
    param([string]$InputName, [int]$ParameterCount)

    return [System.WindowsRuntimeSystemExtensions].GetMethods() |
        Where-Object {
            $_.Name -eq "AsTask" -and
            $_.GetParameters().Count -eq $ParameterCount -and
            $_.GetParameters()[0].ParameterType.Name -eq $InputName
        } |
        Select-Object -First 1
}

# Awaits an IAsyncOperation<T> and returns its value.
function Await-Operation {
    param($Operation, [Type]$ResultType)

    $attempts = @()

    # Strategy 1: poll the async info, then read GetResults(). No bridge at all.
    try {
        $status = Get-AsyncStatus $Operation
        if ($status) {
            $null = Wait-Async $Operation
            return (Get-AsyncResults $Operation)
        }
    }
    catch { $attempts += $_.Exception.Message }

    # Strategy 2: generic AsTask<TResult> closed over the expected result type.
    try {
        $asTask = Find-AsTask "IAsyncOperation``1" 1
        if ($null -ne $asTask) {
            $task = $asTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
            $task.Wait(-1) | Out-Null
            return $task.Result
        }
        $attempts += "generic AsTask overload not found"
    }
    catch {
        $inner = $_.Exception
        if ($null -ne $inner.InnerException) { $inner = $inner.InnerException }
        $attempts += $inner.Message
    }

    # Strategy 3: AsTask<TResult>(IAsyncOperation<TResult>, CancellationToken).
    try {
        $asTask = Find-AsTask "IAsyncOperation``1" 2
        if ($null -ne $asTask) {
            $task = $asTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation, [System.Threading.CancellationToken]::None))
            $task.Wait(-1) | Out-Null
            return $task.Result
        }
        $attempts += "cancellable AsTask overload not found"
    }
    catch {
        $inner = $_.Exception
        if ($null -ne $inner.InnerException) { $inner = $inner.InnerException }
        $attempts += $inner.Message
    }

    throw ("Could not await the Wi-Fi request. " + ($attempts -join " / "))
}

# Awaits an IAsyncAction. Same three strategies; an action produces no value.
function Await-Action {
    param($Action)

    $attempts = @()

    # Strategy 1: poll, then GetResults() to surface any failure. This is the path that used
    # to crash with the AsTask binder error.
    try {
        $status = Get-AsyncStatus $Action
        if ($status) {
            $null = Wait-Async $Action
            return
        }
    }
    catch { $attempts += $_.Exception.Message }

    # Strategy 2: AsTask(IAsyncAction, CancellationToken) by reflection.
    try {
        $asTask = Find-AsTask "IAsyncAction" 2
        if ($null -ne $asTask) {
            $task = $asTask.Invoke($null, @($Action, [System.Threading.CancellationToken]::None))
            $task.Wait(-1) | Out-Null
            return
        }
        $attempts += "cancellable AsTask overload not found"
    }
    catch {
        $inner = $_.Exception
        if ($null -ne $inner.InnerException) { $inner = $inner.InnerException }
        $attempts += $inner.Message
    }

    # Strategy 3: close the generic AsTask<TResult> over object; an action never yields a
    # value, so this is safe when the dedicated overload is missing.
    try {
        $asTask = Find-AsTask "IAsyncOperation``1" 1
        if ($null -ne $asTask) {
            $task = $asTask.MakeGenericMethod([object]).Invoke($null, @($Action))
            $task.Wait(-1) | Out-Null
            return
        }
        $attempts += "generic AsTask overload not found"
    }
    catch {
        $inner = $_.Exception
        if ($null -ne $inner.InnerException) { $inner = $inner.InnerException }
        $attempts += $inner.Message
    }

    throw ("Could not await the Wi-Fi request. " + ($attempts -join " / "))
}

# --- Self-test ---------------------------------------------------------------------------
# Runs the real async-bridge code paths against real WinRT objects, so the failure that broke
# v1.3.8 ("Cannot find an overload for AsTask and the argument count: 1") is caught by CI on a
# Windows runner instead of by an operator. Never touches the tethering API.

function Invoke-SelfTest {
    param([string]$Root = $PSScriptRoot)

    $failures = New-Object System.Collections.Generic.List[string]

    # 1. Both shipped scripts must parse under the shell on this machine.
    foreach ($name in @("start-hotspot.ps1", "stop-hotspot.ps1")) {
        $path = Join-Path $Root $name
        if (-not (Test-Path $path)) { $failures.Add("missing script: $name"); continue }
        $tokens = $null
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        if ($null -ne $errors -and $errors.Count -gt 0) {
            $failures.Add(("{0}: {1} parse error(s), first: {2}" -f $name, $errors.Count, $errors[0].Message))
        }
    }

    # 2. Every AsTask overload the helpers reach for must be discoverable on this Windows.
    foreach ($spec in @(@("IAsyncOperation``1", 1), @("IAsyncOperation``1", 2), @("IAsyncAction", 2))) {
        if ($null -eq (Find-AsTask $spec[0] $spec[1])) {
            $failures.Add(("AsTask overload missing: {0} / {1} parameter(s)" -f $spec[0], $spec[1]))
        }
    }

    # 3. Await a real IAsyncOperation<T>: resolve the temp folder.
    $tempFolder = $null
    try {
        $tempFolder = Await-Operation ([Windows.Storage.StorageFolder]::GetFolderFromPathAsync($env:TEMP)) ([Windows.Storage.StorageFolder])
    }
    catch { $failures.Add("Await-Operation threw: " + $_.Exception.Message) }
    if ($null -eq $tempFolder -and $failures.Count -eq 0) { $failures.Add("Await-Operation returned no StorageFolder") }

    # 4. Await a real IAsyncAction via Await-Action: create then delete a probe file. This is
    #    the exact code path that used to die with the AsTask binder error.
    if ($null -ne $tempFolder) {
        $probeName = "airmesh-selftest-" + [Guid]::NewGuid().ToString("N") + ".tmp"
        try {
            $file = Await-Operation ($tempFolder.CreateFileAsync($probeName, [Windows.Storage.CreationCollisionOption]::GenerateUniqueName)) ([Windows.Storage.StorageFile])
            Await-Action ($file.DeleteAsync([Windows.Storage.StorageDeleteOption]::PermanentDelete))
        }
        catch { $failures.Add("Await-Action threw: " + $_.Exception.Message) }
    }

    # 5. A failed WinRT result must surface, not be swallowed as success.
    $surfaced = $false
    try {
        $missing = [Windows.Storage.StorageFolder]::GetFolderFromPathAsync("Z:\airmesh-does-not-exist")
        $null = Get-AsyncResults $missing
    }
    catch { $surfaced = $true }
    if (-not $surfaced) { $failures.Add("Get-AsyncResults swallowed a WinRT failure") }

    if ($failures.Count -gt 0) {
        Write-Output ("SELFTEST FAIL: " + ($failures -join " | "))
        exit 1
    }
    Write-Output "SELFTEST PASS: async bridge, script parsing and AsTask discovery all work"
    exit 0
}

# --- Hotspot start ------------------------------------------------------------------------

try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime | Out-Null

    # Load the WinRT projections. Without these the type literals below do not resolve.
    [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime] | Out-Null
    [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime] | Out-Null
    [Windows.Networking.NetworkOperators.NetworkOperatorTetheringAccessPointConfiguration, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime] | Out-Null
    [Windows.Storage.StorageFolder, Windows.Storage, ContentType = WindowsRuntime] | Out-Null
    [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime] | Out-Null

    if ($SelfTest) { Invoke-SelfTest $PSScriptRoot }

    # Connection profiles exist whether or not the PC has Internet, which is exactly the
    # offline LAN case AirMesh runs in.
    $profiles = [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()
    $capability = $null
    $usedProfile = $null
    $sawWifi = $false

    foreach ($profile in $profiles) {
        $adapter = $profile.NetworkAdapter
        if ($null -eq $adapter) { continue }
        # IanaInterfaceType 71 = IEEE 802.11 wireless
        if ($adapter.IanaInterfaceType -ne 71) { continue }
        $sawWifi = $true
        try {
            $c = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::GetTetheringCapabilityFromConnectionProfile($profile)
            $name = Get-StateName $c
            if ($null -eq $capability) { $capability = $c; $usedProfile = $profile }
            if ($name -eq "Enabled" -or $name -eq "Allowed") {
                $capability = $c
                $usedProfile = $profile
                break
            }
        }
        catch { continue }
    }

    if ($null -eq $usedProfile) {
        if (-not $sawWifi) {
            Write-Result $false "No Wi-Fi adapter was found on this PC. Use a Wi-Fi USB adapter or connect over Ethernet."
        }
        Write-Result $false "The Wi-Fi adapter is present but has no profile to host from yet. Connect to any Wi-Fi network once (it does not need Internet), then press Start hotspot again."
    }

    $capText = Get-StateName $capability
    if ($capText -match "DisabledByGroupPolicy|DisabledByUser|NetworkOperatorNotAuthorized|WlanDeviceNotAvailable") {
        Write-Result $false ("Windows will not allow a hotspot from this adapter (" + $capText + "). Enable Mobile hotspot in Windows Settings once, then press Start hotspot again.")
    }

    $manager = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($usedProfile)
    if ($null -eq $manager) {
        Write-Result $false "Windows refused to create a tethering manager for this adapter."
    }

    $config = New-Object Windows.Networking.NetworkOperators.NetworkOperatorTetheringAccessPointConfiguration
    $config.Ssid = $Ssid
    if ($Passphrase.Length -ge 8) { $config.Passphrase = $Passphrase }

    Await-Action ($manager.ConfigureAccessPointAsync($config))

    $state = Await-Operation ($manager.StartTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
    $status = Get-StateName $state.Status

    if ($status -ne "Success") {
        $reason = $state.AdditionalErrorMessage
        if ([string]::IsNullOrWhiteSpace($reason)) { $reason = $status }
        if ([string]::IsNullOrWhiteSpace($reason)) { $reason = "Windows reported no reason." }
        Write-Result $false ("Windows could not start the hotspot: " + $reason)
    }

    Write-Result $true ("Hotspot '" + $Ssid + "' is broadcasting.") $status
}
catch {
    $message = $_.Exception.Message
    if ($null -ne $_.Exception.InnerException) { $message = $_.Exception.InnerException.Message }
    if ($message -match "Access is denied|0x80070005") {
        $message = "Windows denied the request. Approve the administrator prompt, then try again."
    }
    Write-Result $false ("Hotspot start failed: " + $message)
}
