# AirMesh Server - stop the Windows Wi-Fi hotspot started by start-hotspot.ps1.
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

try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime | Out-Null
    [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime] | Out-Null
    [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime] | Out-Null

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

    $stopped = $false
    foreach ($profile in [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()) {
        if ($null -eq $profile.NetworkAdapter) { continue }
        if ($profile.NetworkAdapter.IanaInterfaceType -ne 71) { continue }
        try {
            $manager = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)
            if ($null -eq $manager) { continue }
            if ($manager.TetheringOperationalState.ToString() -eq "On") {
                Await-Operation ($manager.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]) | Out-Null
                $stopped = $true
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
    if ($_.Exception.InnerException) { $message = $_.Exception.InnerException.Message }
    Write-Result $false ("Hotspot stop failed: " + $message)
}
