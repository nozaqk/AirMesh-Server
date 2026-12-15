param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("install", "uninstall", "start", "stop", "restart")]
    [string]$Action,
    [string]$InstallDir = "",
    [string]$DataDir = "$env:ProgramData\AirMeshServer",
    [string]$LogPath = ""
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($InstallDir)) {
    $legacyDir = Join-Path $env:ProgramFiles "BitVoid Server"
    $airmeshDir = Join-Path $env:ProgramFiles "AirMesh Server"
    if (Test-Path -LiteralPath $airmeshDir) {
        $InstallDir = $airmeshDir
    } elseif (Test-Path -LiteralPath $legacyDir) {
        $InstallDir = $legacyDir
    } else {
        $InstallDir = $airmeshDir
    }
}

$ServiceName = "AirMeshServer"
$EnvFile = Join-Path $DataDir "server.env"
$WrapperExe = Join-Path $InstallDir "AirMeshServer.exe"

if ([string]::IsNullOrWhiteSpace($LogPath)) {
    $LogPath = Join-Path $DataDir "service-logs\install-service.log"
}

# Records every step (and the reason for any failure) both on the console and in a
# persistent log under the data directory, so the installer and the Desktop app's
# "Read Disk Logs" panel can show what actually happened instead of a generic error.
function Write-Diag {
    param([string]$Message)
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "s"), $Action, $Message
    Write-Host $line
    try {
        $logDir = Split-Path -Parent $LogPath
        if ($logDir -and -not (Test-Path -LiteralPath $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8 -ErrorAction Stop
    } catch {
        # Logging must never mask the real failure being diagnosed.
    }
}

function Test-Elevated {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Invoke-Icacls {
    # icacls writes its errors to stderr; under $ErrorActionPreference = "Stop" PowerShell
    # 5.1 would turn those into terminating errors. Permission fixes must be judged by the
    # exit code alone.
    param([Parameter(Mandatory = $true)][string[]]$Arguments)
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = "SilentlyContinue"
        $null = & icacls.exe @Arguments *>&1
        return $LASTEXITCODE
    } catch {
        return 1
    } finally {
        $ErrorActionPreference = $previous
    }
}

function Test-ServiceRecordPresent {
    # sc.exe query exits nonzero when the service is fully gone. Its stderr is expected
    # output here, so it must not be promoted to a terminating error.
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = "SilentlyContinue"
        & sc.exe query $ServiceName *> $null
        return ($LASTEXITCODE -eq 0)
    } catch {
        return $false
    } finally {
        $ErrorActionPreference = $previous
    }
}

function Write-LogTail {
    param([string]$Path, [int]$Lines = 40)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    Write-Diag "---- $Path ----"
    try {
        # WinSW may still hold the file while the service is stopping, so diagnostics
        # must never be the thing that fails.
        $content = Get-Content -LiteralPath $Path -Tail $Lines -ErrorAction Stop
        $content | ForEach-Object { Write-Diag "  $_" }
    } catch {
        Write-Diag "  (could not read this log: $($_.Exception.Message))"
    }
}

function New-TokenSecret {
    $bytes = New-Object byte[] 48
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return [Convert]::ToBase64String($bytes)
}

function Invoke-WinSw {
    param([Parameter(Mandatory = $true)][string[]]$Arguments)
    if (-not (Test-Path -LiteralPath $WrapperExe -PathType Leaf)) {
        throw "The AirMesh Server service wrapper is missing: $WrapperExe"
    }
    & $WrapperExe @Arguments --install-dir $InstallDir --data-dir $DataDir
    if ($LASTEXITCODE -ne 0) {
        throw "AirMesh Server service wrapper command failed: $($Arguments -join ' ') (exit $LASTEXITCODE)"
    }
}

function Read-EnvTextNormalized {
    param([Parameter(Mandatory = $true)][string]$Path)
    $raw = [System.IO.File]::ReadAllBytes($Path)
    if ($raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF) {
        return [System.Text.Encoding]::UTF8.GetString($raw, 3, $raw.Length - 3)
    }
    if ($raw.Length -ge 2 -and $raw[0] -eq 0xFF -and $raw[1] -eq 0xFE) {
        return [System.Text.Encoding]::Unicode.GetString($raw, 2, $raw.Length - 2)
    }
    if ($raw.Length -ge 2 -and $raw[0] -eq 0xFE -and $raw[1] -eq 0xFF) {
        return [System.Text.Encoding]::BigEndianUnicode.GetString($raw, 2, $raw.Length - 2)
    }
    return [System.Text.Encoding]::UTF8.GetString($raw)
}

function Ensure-DataAndConfig {
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $DataDir "logs") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $DataDir "service-logs") -Force | Out-Null

    $needsWrite = $false
    $map = [ordered]@{}

    if (Test-Path -LiteralPath $EnvFile -PathType Leaf) {
        $text = Read-EnvTextNormalized -Path $EnvFile
        foreach ($rawLine in ($text -split "\r?\n")) {
            $trimmed = $rawLine.Trim()
            if ([string]::IsNullOrWhiteSpace($trimmed) -or $trimmed.StartsWith("#")) {
                continue
            }
            $eqIdx = $trimmed.IndexOf("=")
            if ($eqIdx -gt 0) {
                $k = $trimmed.Substring(0, $eqIdx).Trim()
                $v = $trimmed.Substring($eqIdx + 1).Trim()
                if ($k.Length -gt 0) {
                    $map[$k] = $v
                }
            }
        }
        $existingSecret = if ($map.Contains("AIRMESH_TOKEN_SECRET")) { [string]$map["AIRMESH_TOKEN_SECRET"] } else { "" }
        if ($existingSecret.Length -lt 32 -or $existingSecret.Contains("replace-with-a-long-random-secret")) {
            $map["AIRMESH_TOKEN_SECRET"] = New-TokenSecret
            $needsWrite = $true
        }
        if (-not $map.Contains("AIRMESH_HOST")) { $map["AIRMESH_HOST"] = "0.0.0.0"; $needsWrite = $true }
        if (-not $map.Contains("AIRMESH_PORT")) { $map["AIRMESH_PORT"] = "8787"; $needsWrite = $true }
        if (-not $map.Contains("AIRMESH_DISPLAY_NAME")) { $map["AIRMESH_DISPLAY_NAME"] = "AirMesh Local Server"; $needsWrite = $true }
        if (-not $map.Contains("AIRMESH_USE_OS_DATA_DIR")) { $map["AIRMESH_USE_OS_DATA_DIR"] = "true"; $needsWrite = $true }
        if (-not $map.Contains("AIRMESH_DATA_DIR")) { $map["AIRMESH_DATA_DIR"] = $DataDir; $needsWrite = $true }
        if (-not $map.Contains("AIRMESH_DEPLOYMENT_MODE")) { $map["AIRMESH_DEPLOYMENT_MODE"] = "self-hosted"; $needsWrite = $true }
        if (-not $map.Contains("AIRMESH_NETWORK_MODE")) { $map["AIRMESH_NETWORK_MODE"] = "lan"; $needsWrite = $true }

        $rawBytes = [System.IO.File]::ReadAllBytes($EnvFile)
        if ($rawBytes.Length -ge 2 -and (
            ($rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB) -or
            ($rawBytes[0] -eq 0xFF -and $rawBytes[1] -eq 0xFE) -or
            ($rawBytes[0] -eq 0xFE -and $rawBytes[1] -eq 0xFF)
        )) {
            $needsWrite = $true
        }
    } else {
        $map["AIRMESH_TOKEN_SECRET"] = New-TokenSecret
        $map["AIRMESH_HOST"] = "0.0.0.0"
        $map["AIRMESH_PORT"] = "8787"
        $map["AIRMESH_DISPLAY_NAME"] = "AirMesh Local Server"
        $map["AIRMESH_USE_OS_DATA_DIR"] = "true"
        $map["AIRMESH_DATA_DIR"] = $DataDir
        $map["AIRMESH_DEPLOYMENT_MODE"] = "self-hosted"
        $map["AIRMESH_NETWORK_MODE"] = "lan"
        $needsWrite = $true
    }

    if ($needsWrite) {
        $lines = @()
        foreach ($k in $map.Keys) {
            $lines += "$k=$($map[$k])"
        }
        [System.IO.File]::WriteAllText(
            $EnvFile,
            (($lines -join [Environment]::NewLine) + [Environment]::NewLine),
            [System.Text.UTF8Encoding]::new($false)
        )
    }

}

function Invoke-DataDirAcl {
    # Protects the database, media, backups, logs and token secret: SYSTEM + Administrators only.
    #
    # This MUST run while the service is stopped. The service writes its own wrapper/err/out
    # logs inside this tree; restricting ownership or inheritance underneath a running service
    # is how a previous build left those logs with no usable ACE at all.
    #
    # "Set" semantics, not "modify": every file is rewritten to exactly SYSTEM + Administrators.
    # That repairs damage a previous build caused and cannot leave anything half-applied.

    # 1. Take ownership first. A file whose DACL grants nobody anything cannot be opened for
    #    WRITE_DAC, so the grant step would fail forever; taking ownership grants READ_CONTROL
    #    and WRITE_DAC implicitly. /R recurses, /D suppresses the "already an owner" noise.
    if ((Invoke-Icacls -Arguments @($DataDir, "/setowner", "*S-1-5-32-544", "/T", "/C", "/Q")) -ne 0) {
        Write-Diag "Could not take ownership of every data file; continuing without it."
    }

    # 2. Reset, then grant. Ownership makes the reset legal even on the damaged files.
    if ((Invoke-Icacls -Arguments @($DataDir, "/reset", "/T", "/C", "/Q")) -ne 0) {
        Write-Diag "Could not reset inherited permissions on every data file; continuing without it."
    }
    # /T matters: after /reset every child inherits from %ProgramData%, which grants Users
    # read access. Removing inheritance only on the root would leave that in place below it.
    if ((Invoke-Icacls -Arguments @($DataDir, "/inheritance:r", "/T", "/C", "/Q")) -ne 0) {
        Write-Diag "Could not remove inherited permissions from every data file."
    }
    if ((Invoke-Icacls -Arguments @($DataDir, "/grant:r", "*S-1-5-18:(OI)(CI)(F)", "*S-1-5-32-544:(OI)(CI)(F)", "/T", "/C", "/Q")) -ne 0) {
        throw "Could not secure the AirMesh Server data directory ACL."
    }

    # 3. The environment file separately: it holds the token secret.
    if ((Invoke-Icacls -Arguments @($EnvFile, "/setowner", "*S-1-5-32-544", "/C", "/Q")) -ne 0) {
        Write-Diag "Could not take ownership of the environment file."
    }
    if ((Invoke-Icacls -Arguments @($EnvFile, "/inheritance:r", "/grant:r", "*S-1-5-18:(F)", "*S-1-5-32-544:(F)", "/C", "/Q")) -ne 0) {
        throw "Could not grant the AirMesh Server service access to its environment file."
    }

    # 4. Prove it. If the account that runs the service still cannot read what it needs,
    #    fail here with a clear cause instead of letting WinSW abort with a bare 1064.
    foreach ($probe in @($EnvFile, $DataDir)) {
        try {
            $null = Get-Item -LiteralPath $probe -Force -ErrorAction Stop
        } catch {
            throw ("Cannot read '$probe' after applying permissions: " + $_.Exception.Message)
        }
    }
    Write-Diag "Data directory and environment file ACLs applied (SYSTEM and Administrators only)."
}

function Wait-ServiceAndIpcReady {
    param([int]$TimeoutSeconds = 20)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq "Running") {
            try {
                $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', 'airmesh-server-admin', [System.IO.Pipes.PipeDirection]::InOut)
                try { $pipe.Connect(250); return $true } finally { $pipe.Dispose() }
            } catch {
                # Pipe not ready yet.
            }
        }
        Start-Sleep -Milliseconds 500
    }

    $finalSvc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($finalSvc -and $finalSvc.Status -eq "Running") {
        return $true
    }
    return $false
}

function Write-ServiceFailureDiagnostics {
    Write-Diag "Collecting service failure diagnostics."

    $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($svc) {
        Write-Diag ("Service status: {0}" -f $svc.Status)
    } else {
        Write-Diag "Service status: not registered with the Service Control Manager."
    }

    $previous = $ErrorActionPreference
    $ErrorActionPreference = "SilentlyContinue"
    try {
        & sc.exe qc $ServiceName *>&1 | ForEach-Object { Write-Diag "sc qc: $_" }
        & sc.exe query $ServiceName *>&1 | ForEach-Object { Write-Diag "sc query: $_" }
    } catch {
        Write-Diag "sc.exe diagnostics unavailable: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $previous
    }

    foreach ($required in @(
        (Join-Path $InstallDir "AirMeshServer.exe"),
        (Join-Path $InstallDir "AirMeshServer.xml"),
        (Join-Path $InstallDir "runtime\node.exe"),
        (Join-Path $InstallDir "server\src\server.js"),
        $EnvFile
    )) {
        Write-Diag ("Present [{0}]: {1}" -f (Test-Path -LiteralPath $required), $required)
    }

    Write-LogTail (Join-Path $DataDir "service-logs\AirMeshServer.wrapper.log") 40
    Write-LogTail (Join-Path $DataDir "service-logs\AirMeshServer.err.log") 60
    Write-LogTail (Join-Path $DataDir "service-logs\AirMeshServer.out.log") 60
    Write-LogTail (Join-Path $DataDir "logs\airmesh-server.log") 60

    # When the log files themselves are unreadable, the Windows event log is the only
    # remaining source: WinSW records service start failures there.
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "SilentlyContinue"
    try {
        Get-WinEvent -FilterHashtable @{
            LogName      = "System"
            ProviderName = "Service Control Manager"
            StartTime    = (Get-Date).AddMinutes(-10)
        } -MaxEvents 20 -ErrorAction SilentlyContinue |
            ForEach-Object { Write-Diag ("event: " + ($_.Message -replace "`r|`n", " ")) }
    } catch {
        Write-Diag "Windows event log unavailable: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $previous
    }
}

function Remove-ExistingService {
    $existing = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if (-not $existing) { return }

    if (Test-Path -LiteralPath $WrapperExe -PathType Leaf) {
        if ($existing.Status -ne "Stopped") {
            try { Invoke-WinSw -Arguments @("stop") } catch {
                Stop-Service -Name $ServiceName -Force -ErrorAction SilentlyContinue
            }
        }
        try {
            Invoke-WinSw -Arguments @("uninstall")
        } catch {
            & sc.exe delete $ServiceName | Out-Null
        }
    } else {
        if ($existing.Status -ne "Stopped") {
            Stop-Service -Name $ServiceName -Force -ErrorAction SilentlyContinue
        }
        & sc.exe delete $ServiceName | Out-Null
    }
    # A deleted service lingers in the SCM until every handle is closed. Re-creating it
    # too early fails with 1072 (ERROR_SERVICE_MARKED_FOR_DELETE), so wait for both the
    # service object and the SCM record to disappear before reinstalling.
    #
    # NOTE: never pipe a native command's stderr (2>&1) while $ErrorActionPreference is
    # "Stop". PowerShell 5.1 turns the resulting ErrorRecord into a NativeCommandError
    # that terminates the script - which is exactly what "service does not exist" is
    # here, so the check would always throw instead of reporting "gone".
    for ($i = 0; $i -lt 60; $i++) {
        $serviceGone = -not (Get-Service -Name $ServiceName -ErrorAction SilentlyContinue)
        $recordGone = -not (Test-ServiceRecordPresent)
        if ($serviceGone -and $recordGone) {
            Write-Diag "Previous service fully removed."
            return
        }
        Start-Sleep -Milliseconds 500
    }
    throw ("The previous AirMesh Server service is still being removed by Windows " +
        "(it is marked for deletion). Restart the computer, then run setup again.")
}

Write-Diag "AirMesh Server service script starting. InstallDir=$InstallDir DataDir=$DataDir"

if (-not (Test-Elevated)) {
    Write-Diag "Not running elevated: administrator rights are required to configure a Windows service."
    exit 5
}

try {
    switch ($Action) {
        "install" {
            # Never change permissions while the previous service is writing logs.
            Remove-ExistingService
            if (Test-Path -LiteralPath $EnvFile -PathType Leaf) {
                [void](Invoke-Icacls -Arguments @($EnvFile, "/setowner", "*S-1-5-32-544", "/C", "/Q"))
                [void](Invoke-Icacls -Arguments @($EnvFile, "/inheritance:r", "/grant:r", "*S-1-5-18:(F)", "*S-1-5-32-544:(F)", "/C", "/Q"))
            }
            Ensure-DataAndConfig
            if (-not (Test-Path -LiteralPath (Join-Path $InstallDir "runtime\node.exe") -PathType Leaf)) {
                throw "Bundled Node.js runtime was not found under $InstallDir."
            }
            if (-not (Test-Path -LiteralPath (Join-Path $InstallDir "server\src\server.js") -PathType Leaf)) {
                throw "AirMesh Server entry point was not found under $InstallDir."
            }
            if (-not (Test-Path -LiteralPath (Join-Path $InstallDir "AirMeshServer.xml") -PathType Leaf)) {
                throw "AirMesh Server service configuration is missing."
            }

            # Stop and delete the old service BEFORE touching ACLs: restricting ownership or
            # inheritance in a tree the running service is still writing to is what breaks it.
            Invoke-DataDirAcl
            Invoke-WinSw -Arguments @("install")
            Invoke-WinSw -Arguments @("start")

            if (-not (Wait-ServiceAndIpcReady -TimeoutSeconds 45)) {
                Write-ServiceFailureDiagnostics
                throw "AirMesh Server service stopped during startup. Review the diagnostics above."
            }

            if (-not (Get-NetFirewallRule -DisplayName "AirMesh Server (Private LAN)" -ErrorAction SilentlyContinue)) {
                try {
                    New-NetFirewallRule -DisplayName "AirMesh Server (Private LAN)" -Direction Inbound -Protocol TCP -LocalPort 8787 -Action Allow -Profile Private | Out-Null
                } catch {
                    # A missing firewall rule only affects remote access; never fail the install for it.
                    Write-Diag "Could not add the private-LAN firewall rule: $($_.Exception.Message)"
                }
            }
            Write-Diag "AirMesh Server Windows Service installed and running."
            Write-Diag "Persistent data is stored at $DataDir and is preserved by upgrades and uninstall."
        }
        "uninstall" {
            Remove-ExistingService
            Remove-NetFirewallRule -DisplayName "AirMesh Server (Private LAN)" -ErrorAction SilentlyContinue
            Write-Diag "AirMesh Server service removed. Persistent data at $DataDir was intentionally preserved."
        }
        "start" {
            Invoke-WinSw -Arguments @("start")
            if (-not (Wait-ServiceAndIpcReady -TimeoutSeconds 45)) {
                Write-ServiceFailureDiagnostics
                throw "AirMesh Server service did not remain running after start."
            }
            Write-Diag "AirMesh Server service started."
        }
        "stop" {
            Invoke-WinSw -Arguments @("stop")
            Write-Diag "AirMesh Server service stopped."
        }
        "restart" {
            $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -ne "Stopped") {
                Invoke-WinSw -Arguments @("stop")
            }
            Invoke-WinSw -Arguments @("start")
            if (-not (Wait-ServiceAndIpcReady -TimeoutSeconds 45)) {
                Write-ServiceFailureDiagnostics
                throw "AirMesh Server service did not remain running after restart."
            }
            Write-Diag "AirMesh Server service restarted."
        }
    }
    exit 0
} catch {
    Write-Diag "FAILED: $($_.Exception.Message)"
    Write-ServiceFailureDiagnostics
    exit 1
}
