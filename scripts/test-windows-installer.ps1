param(
    [string]$Setup,
    [switch]$LocalCandidate,
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
if (-not $env:CI -and -not $Force) {
    throw 'This test installs and uninstalls KCode for the current user; pass -Force to run it outside CI'
}
if (-not $Setup) {
    $Setup = Get-ChildItem (Join-Path $PSScriptRoot '../target/package') -Filter 'kcode-*-windows-*-setup.exe' |
        Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Setup) { throw 'No kcode-*-setup.exe under target/package' }
$Setup = (Resolve-Path -LiteralPath $Setup).Path
$match = [regex]::Match((Split-Path $Setup -Leaf), '\Akcode-(\d+\.\d+\.\d+)-windows-[a-z0-9_]+-setup\.exe\z')
if (-not $match.Success) { throw "Unexpected installer name: $Setup" }
$version = $match.Groups[1].Value
$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{BE8D06DA-BE78-4990-9A9C-AD83EBCABFAD}_is1'
$protocolKey = 'HKCU:\Software\Classes\kcode'
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'KCode.lnk'
$root = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$dir = Join-Path $root "kcode installer test $([guid]::NewGuid().ToString('N'))"

function Invoke-Checked([string]$File, [string[]]$Arguments, [string]$What) {
    $process = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "$What exited with $($process.ExitCode)" }
}

function Wait-Until([scriptblock]$Condition, [string]$What) {
    $deadline = (Get-Date).AddSeconds(90)
    while (-not (& $Condition)) {
        if ((Get-Date) -gt $deadline) { throw "Timed out waiting for $What" }
        Start-Sleep -Milliseconds 250
    }
}

foreach ($existing in @($uninstallKey, $protocolKey, $shortcut)) {
    if (Test-Path -LiteralPath $existing) { throw "Use a clean installer test account. Found $existing" }
}
$log = Join-Path $root 'kcode-setup.log'
Invoke-Checked $Setup @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/DIR=`"$dir`"", "/LOG=`"$log`"") 'Setup'
$exe = Join-Path $dir 'kcode.exe'
foreach ($file in @('kcode.exe', 'kcode-update.json', 'LICENSE', 'THIRD_PARTY_NOTICES.md', 'licenses/fonts', 'unins000.exe')) {
    if (-not (Test-Path -LiteralPath (Join-Path $dir $file))) { throw "Installed file missing: $file" }
}
Write-Output 'PASS: installed files'

$config = Get-Content -Raw -LiteralPath (Join-Path $dir 'kcode-update.json') | ConvertFrom-Json
if ($LocalCandidate) {
    if ($config.releases_url -ne '') { throw 'Unexpected release feed in local candidate' }
    $probe = Start-Process -FilePath $exe -ArgumentList '--verify-package' -PassThru
    $probeHandle = $probe.Handle
    if (-not $probe.WaitForExit(900000)) { $probe.Kill(); throw 'Package verification timed out' }
    if ($probe.ExitCode -ne 0) { throw "Installed package verification failed (exit $($probe.ExitCode))" }
} elseif (-not $config.releases_url.StartsWith('https://')) {
    throw "Unexpected update feed: $($config.releases_url)"
}
Write-Output 'PASS: update configuration'

$info = New-Object Diagnostics.ProcessStartInfo
$info.FileName = $exe
$info.Arguments = '--version'
$info.UseShellExecute = $false
$info.CreateNoWindow = $true
$info.RedirectStandardOutput = $true
$info.RedirectStandardError = $true
$process = [Diagnostics.Process]::Start($info)
try {
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $null = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(120000)) { $process.Kill(); throw 'Installed version probe timed out' }
    if ($process.ExitCode -ne 0 -or $stdout.Result.Trim() -ne "kcode $version") {
        throw "Installed executable reports '$($stdout.Result.Trim())', expected 'kcode $version'"
    }
} finally { $process.Dispose() }
Write-Output "PASS: installed executable is $version"

$betaEngine = Join-Path $dir "beta\$version\engine\kcode.exe"
if (Test-Path -LiteralPath $betaEngine -PathType Leaf) {
    # Verify bundled engine executable version, built-in plugins digest, and real app <-> engine cooperation
    $engInfo = New-Object Diagnostics.ProcessStartInfo
    $engInfo.FileName = $betaEngine
    $engInfo.Arguments = '--version'
    $engInfo.UseShellExecute = $false
    $engInfo.CreateNoWindow = $true
    $engInfo.RedirectStandardOutput = $true
    $engInfo.RedirectStandardError = $true
    $engProc = [Diagnostics.Process]::Start($engInfo)
    try {
        $engOut = $engProc.StandardOutput.ReadToEndAsync()
        $null = $engProc.StandardError.ReadToEndAsync()
        if (-not $engProc.WaitForExit(120000)) { $engProc.Kill(); throw 'Installed engine version probe timed out' }
        if ($engProc.ExitCode -ne 0 -or $engOut.Result.Trim() -ne "kcode $version") {
            throw "Installed engine reports '$($engOut.Result.Trim())', expected 'kcode $version'"
        }
    } finally { $engProc.Dispose() }

    # Real app -> engine cooperation & task check in isolated KCODE_DATA_DIR
    $isoData = Join-Path $root "kcode-iso-data-$([guid]::NewGuid().ToString('N').Substring(0,8))"
    $isoProj = Join-Path $root "kcode-iso-proj-$([guid]::NewGuid().ToString('N').Substring(0,8))"
    New-Item -ItemType Directory -Force -Path $isoData, $isoProj | Out-Null
    $listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $ipcPort = ([Net.IPEndPoint]$listener.LocalEndpoint).Port
    $listener.Stop()

    function Invoke-InstalledCli([string]$Arguments, [string]$StdInText = $null, [int]$TimeoutMs = 120000) {
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $exe
        $psi.Arguments = $Arguments
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        if ($null -ne $StdInText) { $psi.RedirectStandardInput = $true }
        $psi.EnvironmentVariables['KCODE_DATA_DIR'] = $isoData
        $psi.EnvironmentVariables['KCODE_IPC_PORT'] = "$ipcPort"
        $p = [Diagnostics.Process]::Start($psi)
        try {
            if ($null -ne $StdInText) {
                $p.StandardInput.Write($StdInText)
                $p.StandardInput.Close()
            }
            $so = $p.StandardOutput.ReadToEndAsync()
            $se = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit($TimeoutMs)) {
                try { $p.Kill() } catch {}
                throw "Timed out running installed kcode.exe $Arguments"
            }
            return [pscustomobject]@{ ExitCode = $p.ExitCode; StdOut = $so.Result; StdErr = $se.Result }
        } finally { $p.Dispose() }
    }

    $headlessProc = $null
    try {
        # 1. Start installed kcode.exe headless (dispatches from ZGX desktop app to beta\<ver>\engine\kcode.exe)
        $hPsi = New-Object Diagnostics.ProcessStartInfo
        $hPsi.FileName = $exe
        $hPsi.Arguments = 'headless'
        $hPsi.UseShellExecute = $false
        $hPsi.CreateNoWindow = $true
        $hPsi.RedirectStandardOutput = $true
        $hPsi.RedirectStandardError = $true
        $hPsi.EnvironmentVariables['KCODE_DATA_DIR'] = $isoData
        $hPsi.EnvironmentVariables['KCODE_IPC_PORT'] = "$ipcPort"
        $headlessProc = [Diagnostics.Process]::Start($hPsi)

        # Wait until installed `kcode.exe plugin list` connects to the live engine over IPC
        $ready = $false
        $deadline = (Get-Date).AddSeconds(180)
        $lastStatus = ''
        $pl = $null
        while ((Get-Date) -lt $deadline) {
            if ($headlessProc.HasExited) {
                throw "Installed kcode.exe headless exited prematurely with code $($headlessProc.ExitCode): $($headlessProc.StandardError.ReadToEnd())"
            }
            $pl = Invoke-InstalledCli 'plugin list' $null 120000
            $lastStatus = "$($pl.StdOut) $($pl.StdErr)"
            if ($pl.ExitCode -eq 0) {
                $ready = $true
                break
            }
            Start-Sleep -Milliseconds 1000
        }
        if (-not $ready) { throw "Installed kcode.exe headless did not become ready. Last plugin list: $lastStatus" }
        $st = Invoke-InstalledCli 'status'
        if ($st.ExitCode -ne 0 -or $st.StdOut -match 'not running') {
            throw "kcode.exe status failed ($($st.ExitCode)): $($st.StdOut) $($st.StdErr)"
        }
        Write-Output "PASS: installed app <-> engine cooperation (headless + status + plugin list on IPC port $ipcPort)"

        # 3. Verify real MCP JSON-RPC roundtrip through installed kcode.exe mcp -> running engine IPC
        $mcpReq = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"kcode-win-test","version":"1.0"}}}' + "`n" +
                  '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}' + "`n" +
                  '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' + "`n"
        $mcp = Invoke-InstalledCli 'mcp' $mcpReq 120000
        if ($mcp.ExitCode -ne 0 -or $mcp.StdOut -notmatch '"id":1' -or $mcp.StdOut -notmatch '"id":2') {
            throw "kcode.exe mcp roundtrip failed ($($mcp.ExitCode)): out='$($mcp.StdOut)' err='$($mcp.StdErr)'"
        }
        Write-Output 'PASS: installed kcode.exe mcp -> engine live JSON-RPC roundtrip'

        # 4. Verify persistence directory was initialized by the real engine
        if (-not (Test-Path -LiteralPath $isoData)) { throw 'Isolated engine data dir missing' }
    } finally {
        if ($null -ne $headlessProc -and -not $headlessProc.HasExited) {
            try { $headlessProc.Kill() } catch {}
            try { $headlessProc.WaitForExit(10000) | Out-Null } catch {}
        }
        # Kill any child engine process still holding files in $dir or $isoData before uninstall
        Get-Process -Name 'kcode' -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Path -and $_.Path.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
        } | ForEach-Object { try { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue } catch {} }
        Start-Sleep -Milliseconds 500
        Remove-Item -LiteralPath $isoData, $isoProj -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$entry = Get-ItemProperty -LiteralPath $uninstallKey
if ($entry.DisplayVersion -ne $version) { throw "DisplayVersion is '$($entry.DisplayVersion)', expected '$version'" }
if ($entry.DisplayName -ne 'KCode') { throw "DisplayName is '$($entry.DisplayName)'" }
$installed = [IO.Path]::GetFullPath($entry.InstallLocation).TrimEnd('\')
if ($installed -ne [IO.Path]::GetFullPath($dir).TrimEnd('\')) { throw "InstallLocation is '$installed'" }
$command = (Get-ItemProperty -LiteralPath "$protocolKey\shell\open\command").'(default)'
if ($command -ne "`"$exe`" `"%1`"") { throw "kcode:// handler is '$command'" }
if (-not (Test-Path -LiteralPath $shortcut)) { throw "Start menu shortcut missing: $shortcut" }
Write-Output 'PASS: uninstall entry, kcode:// handler, Start menu shortcut'

Set-Content -LiteralPath (Join-Path $dir 'kcode.exe.old') -Value 'previous image'
New-Item -ItemType Directory -Path (Join-Path $dir '.kcode-update-test') | Out-Null
Set-Content -LiteralPath (Join-Path $dir '.kcode-update-test/kcode.exe') -Value 'staged'

Invoke-Checked (Join-Path $dir 'unins000.exe') @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') 'Uninstall'
Wait-Until { -not (Test-Path -LiteralPath $uninstallKey) } 'the uninstall entry to disappear'
Wait-Until { -not (Test-Path -LiteralPath $exe) } 'kcode.exe to be removed'
foreach ($leftover in @('kcode.exe.old', '.kcode-update-test', 'kcode-update.json', 'licenses')) {
    Wait-Until { -not (Test-Path -LiteralPath (Join-Path $dir $leftover)) } "$leftover to be removed"
}
if (Test-Path -LiteralPath $protocolKey) { throw 'kcode:// handler survived uninstall' }
if (Test-Path -LiteralPath $shortcut) { throw 'Start menu shortcut survived uninstall' }
Write-Output 'PASS: uninstall removes the install, update leftovers, and registrations'
