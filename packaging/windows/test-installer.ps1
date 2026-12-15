# Run on an isolated, elevated Windows CI runner. Tests the real setup and PowerShell 5.1.
param([Parameter(Mandatory = $true)][string]$SetupExe)
$ErrorActionPreference = 'Stop'
$installDir = Join-Path $env:RUNNER_TEMP 'AirMesh Installer Test'
$dataDir = Join-Path $env:ProgramData 'AirMeshServer'
$setupExe = (Resolve-Path $SetupExe).Path
$installLog = Join-Path $env:RUNNER_TEMP 'airmesh-setup-test.log'

function Assert-Healthy {
    for ($i = 0; $i -lt 45; $i++) {
        try {
            $reply = Invoke-WebRequest -UseBasicParsing -Uri 'http://127.0.0.1:8787/api/v1/health' -TimeoutSec 2
            if ($reply.StatusCode -eq 200 -and (Get-Service AirMeshServer).Status -eq 'Running') { return }
        } catch { }
        Start-Sleep -Seconds 1
    }
    throw 'Service failed to become healthy'
}
function Run-Setup {
    $args = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/TASKS=installservice', "/DIR=`"$installDir`"", "/LOG=`"$installLog`"")
    $proc = Start-Process -FilePath $setupExe -ArgumentList $args -Wait -PassThru
    if ($proc.ExitCode -ne 0) { throw "Setup exited $($proc.ExitCode)" }
    Assert-Healthy
}
try {
    Run-Setup
    $envFile = Join-Path $dataDir 'server.env'
    $before = [IO.File]::ReadAllText($envFile)
    if ($before -notmatch 'AIRMESH_TOKEN_SECRET=.{32,}') { throw 'Missing secret' }
    # Exercise the shipped helper using Windows PowerShell 5.1, not pwsh.
    $helper = Join-Path $installDir 'packaging\windows\install-service.ps1'
    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $helper -Action stop -InstallDir $installDir -DataDir $dataDir
    if ($LASTEXITCODE -ne 0) { throw 'PowerShell 5.1 service stop failed' }
    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $helper -Action start -InstallDir $installDir -DataDir $dataDir
    if ($LASTEXITCODE -ne 0) { throw 'PowerShell 5.1 service start failed' }
    Assert-Healthy
    Run-Setup # live upgrade while service is running
    if ([IO.File]::ReadAllText($envFile) -ne $before) { throw 'Live upgrade changed protected configuration' }
    $uninstall = Join-Path $installDir 'unins000.exe'
    $proc = Start-Process -FilePath $uninstall -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART' -Wait -PassThru
    if ($proc.ExitCode -ne 0 -or (Get-Service AirMeshServer -ErrorAction SilentlyContinue)) { throw 'Uninstall failed to remove service' }
    if (-not (Test-Path $envFile)) { throw 'Uninstall removed user configuration' }
} catch {
    $reason = $_.Exception.Message
    $evidence = @("Installer test failed: $reason")
    if (Test-Path $installLog) { $evidence += Get-Content $installLog -Tail 40 }
    foreach ($log in @("$dataDir\service-logs\install-service.log", "$dataDir\service-logs\AirMeshServer.wrapper.log", "$dataDir\service-logs\AirMeshServer.err.log")) {
        if (Test-Path $log) { $evidence += Get-Content $log -Tail 25 }
    }
    $annotation = ($evidence -join ' ') -replace '%','%25' -replace "`r|`n",' '
    if ($annotation.Length -gt 60000) { $annotation = $annotation.Substring(0,60000) }
    Write-Host "::error file=packaging/windows/test-installer.ps1::$annotation"
    & sc.exe queryex AirMeshServer
    & sc.exe qc AirMeshServer
    foreach ($path in @($installLog, "$dataDir\service-logs\install-service.log", "$dataDir\logs\airmesh-server.log", "$dataDir\service-logs\AirMeshServer.wrapper.log", "$dataDir\service-logs\AirMeshServer.err.log", "$dataDir\service-logs\AirMeshServer.out.log")) {
        if (Test-Path $path) { Write-Host "---- $path ----"; Get-Content $path -Tail 100 }
    }
    throw
} finally {
    if (Test-Path (Join-Path $installDir 'AirMeshServer.exe')) {
        & (Join-Path $installDir 'AirMeshServer.exe') uninstall --install-dir $installDir
    }
}
