param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("install", "uninstall", "start", "stop", "restart")]
    [string]$Action,
    [string]$InstallDir = "",
    [string]$DataDir = "$env:ProgramData\AirMeshServer"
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
    & $WrapperExe @Arguments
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

    # Restrict the database, media, backups, logs, and token secret to SYSTEM and local administrators.
    & icacls.exe $DataDir /inheritance:r /grant:r "*S-1-5-18:(OI)(CI)(F)" "*S-1-5-32-544:(OI)(CI)(F)" /T /C | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not secure the AirMesh Server data directory ACL."
    }

    # The Server service runs as LocalSystem and must read the protected environment file.
    # Grant it explicitly on the file itself so inherited or newly created ACL state cannot block it.
    & icacls.exe $EnvFile /inheritance:r /grant:r "*S-1-5-18:(F)" "*S-1-5-32-544:(F)" | Write-Host
    if ($LASTEXITCODE -ne 0) {
        throw "Could not grant the AirMesh Server service access to its environment file."
    }
    Write-Host "Protected environment file ACL:"
    & icacls.exe $EnvFile | Write-Host
}

function Wait-ServiceAndIpcReady {
    param([int]$TimeoutSeconds = 20)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq "Running") {
            try {
                $pipes = @([System.IO.Directory]::GetFiles("\\.\pipe\", "*airmesh-server-admin*"))
                if ($pipes.Count -gt 0) {
                    return $true
                }
            } catch {
                # Keep polling while named pipe initializes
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
    foreach ($logFile in @(
        (Join-Path $DataDir "logs\airmesh-server.log"),
        (Join-Path $DataDir "service-logs\AirMeshServer.err.log"),
        (Join-Path $DataDir "service-logs\AirMeshServer.out.log"),
        (Join-Path $DataDir "service-logs\AirMeshServer.wrapper.log")
    )) {
        if (Test-Path -LiteralPath $logFile -PathType Leaf) {
            Write-Host "---- $logFile ----"
            Get-Content -LiteralPath $logFile -Tail 60 | Write-Host
        }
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
    for ($i = 0; $i -lt 20; $i++) {
        if (-not (Get-Service -Name $ServiceName -ErrorAction SilentlyContinue)) { return }
        Start-Sleep -Milliseconds 500
    }
    throw "The previous AirMesh Server service could not be removed."
}

switch ($Action) {
    "install" {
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

        Remove-ExistingService
        Invoke-WinSw -Arguments @("install")
        Invoke-WinSw -Arguments @("start")

        if (-not (Wait-ServiceAndIpcReady -TimeoutSeconds 25)) {
            Write-ServiceFailureDiagnostics
            throw "AirMesh Server service stopped during startup. Review logs under $DataDir\service-logs."
        }

        if (-not (Get-NetFirewallRule -DisplayName "AirMesh Server (Private LAN)" -ErrorAction SilentlyContinue)) {
            New-NetFirewallRule -DisplayName "AirMesh Server (Private LAN)" -Direction Inbound -Protocol TCP -LocalPort 8787 -Action Allow -Profile Private | Out-Null
        }
        Write-Host "AirMesh Server Windows Service installed and running."
        Write-Host "Persistent data is stored at $DataDir and will be preserved by upgrades and uninstall."
    }
    "uninstall" {
        Remove-ExistingService
        Remove-NetFirewallRule -DisplayName "AirMesh Server (Private LAN)" -ErrorAction SilentlyContinue
        Write-Host "AirMesh Server service removed. Persistent data at $DataDir was intentionally preserved."
    }
    "start" {
        Invoke-WinSw -Arguments @("start")
        if (-not (Wait-ServiceAndIpcReady -TimeoutSeconds 20)) {
            Write-ServiceFailureDiagnostics
            throw "AirMesh Server service did not remain running after start."
        }
    }
    "stop"    { Invoke-WinSw -Arguments @("stop") }
    "restart" {
        $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -ne "Stopped") {
            Invoke-WinSw -Arguments @("stop")
        }
        Invoke-WinSw -Arguments @("start")
        if (-not (Wait-ServiceAndIpcReady -TimeoutSeconds 20)) {
            Write-ServiceFailureDiagnostics
            throw "AirMesh Server service did not remain running after restart."
        }
    }
}
