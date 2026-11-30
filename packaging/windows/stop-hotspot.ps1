# AirMesh Server - stop the Windows Wi-Fi hotspot started by start-hotspot.ps1.
#
# WinRT async results are awaited by reflection here for the same reason as in the start
# script: Windows PowerShell's method binder cannot reliably bind the generic AsTask
# extensions and throws "Cannot find an overload for AsTask and the argument count: 1".
#
# Usage:  stop-hotspot.ps1 [-Json]

param([switch]$Json)

$ErrorActionPreference = "Stop"

function Write-Result {
    param([bool]$Ok, [string]$Message)

    if ($Json) {
        $payload = [ordered]@{ ok = $Ok; error = if ($Ok) { $null } else { $Message } }
        [Console]::Out.WriteLine(($payload | ConvertTo-Json -Compress))
    }
    elseif ($Ok) { Write-Output "OK: $Message" }
    else { Write-Output ("ERROR: " + $Message) }

    if (-not $Ok) { exit 1 }
    exit 0
}

function Get-StateName {
    param($Value)
    if ($null -eq $Value) { return "" }
    try { return [string]$Value } catch { return "" }
}

$script:asTaskForOperation = $null

function Await-Operation {
    param($Operation, [Type]$ResultType)

    if ($null -eq $script:asTaskForOperation) {
        $script:asTaskForOperation = [System.WindowsRuntimeSystemExtensions].GetMethods() |
            Where-Object {
                $_.Name -eq "AsTask" -and
                $_.GetParameters().Count -eq 1 -and
                $_.GetParameters()[0].ParameterType.Name -eq "IAsyncOperation``1"
            } |
            Select-Object -First 1
    }

    if ($null -eq $script:asTaskForOperation) { throw "This Windows build cannot complete the Wi-Fi request." }

    try {
        $asTask = $script:asTaskForOperation.MakeGenericMethod($ResultType)
        $task = $asTask.Invoke($null, @($Operation))
        $task.Wait(-1) | Out-Null
        return $task.Result
    }
    catch [System.Reflection.TargetInvocationException] {
        throw $_.Exception.InnerException
    }
}

try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime | Out-Null
    [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime] | Out-Null
    [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime] | Out-Null

    $stopped = $false
    foreach ($profile in [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()) {
        $adapter = $profile.NetworkAdapter
        if ($null -eq $adapter) { continue }
        if ($adapter.IanaInterfaceType -ne 71) { continue }
        try {
            $manager = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)
            if ($null -eq $manager) { continue }
            if ((Get-StateName $manager.TetheringOperationalState) -eq "On") {
                $result = Await-Operation ($manager.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
                if ((Get-StateName $result.Status) -eq "Success") { $stopped = $true }
            }
        }
        catch {
            continue
        }
    }

    Write-Result $true $(if ($stopped) { "Hotspot stopped." } else { "No active AirMesh hotspot was running." })
}
catch {
    $message = $_.Exception.Message
    if ($null -ne $_.Exception.InnerException) { $message = $_.Exception.InnerException.Message }
    Write-Result $false ("Hotspot stop failed: " + $message)
}
