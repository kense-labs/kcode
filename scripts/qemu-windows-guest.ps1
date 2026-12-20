# Runs inside a local Windows 11 QEMU guest (x64 or ARM64) to verify a staged portable ZIP,
# compile the Inno Setup installer, and run full install/run/cooperation/uninstall tests.
# Compatible with Windows PowerShell 5.1 and PowerShell 7+.
param(
    [Parameter(Mandatory = $true)][ValidateSet('win32-x64', 'win32-arm64')][string]$Target,
    [Parameter(Mandatory = $true)][string]$Version,
    [Parameter(Mandatory = $true)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ZipSha256,
    [Parameter(Mandatory = $true)][string]$WorkDir
)

$ErrorActionPreference = 'Stop'

function Get-NativeCpu {
    $arch = $env:PROCESSOR_ARCHITECTURE
    if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
    switch ($arch.ToUpperInvariant()) {
        'AMD64' { return 'x86_64' }
        'ARM64' { return 'aarch64' }
        default { throw "Unsupported Windows architecture: $arch" }
    }
}

function Get-PeMachine([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $reader = New-Object IO.BinaryReader($stream)
        $stream.Position = 0x3C
        $peOffset = $reader.ReadUInt32()
        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x4550) { throw "Not a PE executable: $Path" }
        return $reader.ReadUInt16()
    } finally {
        $stream.Dispose()
    }
}

function Invoke-Probe([string]$Exe, [string]$Arguments, [int]$TimeoutMs = 30000) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = [Diagnostics.Process]::Start($psi)
    try {
        $stdout = $proc.StandardOutput.ReadToEndAsync()
        $stderr = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit($TimeoutMs)) {
            try { $proc.Kill() } catch {}
            throw "Timed out running $Exe $Arguments"
        }
        return [pscustomobject]@{
            ExitCode = $proc.ExitCode
            StdOut   = $stdout.Result.Trim()
            StdErr   = $stderr.Result.Trim()
        }
    } finally {
        $proc.Dispose()
    }
}

function Get-StagedBuiltinsDigest([string]$ManifestPath) {
    $manifest = Get-Content -Raw -LiteralPath $ManifestPath | ConvertFrom-Json
    $ms = New-Object IO.MemoryStream
    try {
        $utf8 = New-Object Text.UTF8Encoding($false)
        $header = $utf8.GetBytes("kcode-builtins-v1`n")
        $ms.Write($header, 0, $header.Length)
        [string[]]$pluginIds = @($manifest.builtins_sha256.PSObject.Properties | ForEach-Object { $_.Name })
        [Array]::Sort($pluginIds, [StringComparer]::Ordinal)
        foreach ($pluginId in $pluginIds) {
            $filesObj = $manifest.builtins_sha256.$pluginId
            $pidBytes = $utf8.GetBytes($pluginId)
            $pidLen = [BitConverter]::GetBytes([uint64]$pidBytes.Length)
            [string[]]$relPaths = @($filesObj.PSObject.Properties | ForEach-Object { $_.Name })
            [Array]::Sort($relPaths, [StringComparer]::Ordinal)
            foreach ($relPath in $relPaths) {
                $relBytes = $utf8.GetBytes($relPath)
                $relLen = [BitConverter]::GetBytes([uint64]$relBytes.Length)
                $digBytes = $utf8.GetBytes(([string]$filesObj.$relPath).ToLowerInvariant())
                $digLen = [BitConverter]::GetBytes([uint64]$digBytes.Length)
                $ms.Write($pidLen, 0, 8); $ms.Write($pidBytes, 0, $pidBytes.Length)
                $ms.Write($relLen, 0, 8); $ms.Write($relBytes, 0, $relBytes.Length)
                $ms.Write($digLen, 0, 8); $ms.Write($digBytes, 0, $digBytes.Length)
            }
        }
        $sha = [Security.Cryptography.SHA256]::Create()
        try {
            return (($sha.ComputeHash($ms.ToArray()) | ForEach-Object { $_.ToString('x2') }) -join '')
        } finally {
            $sha.Dispose()
        }
    } finally {
        $ms.Dispose()
    }
}

function Find-OrInstallInnoSetup {
    $bases = @(${env:ProgramFiles(x86)}, $env:ProgramFiles, "$env:LOCALAPPDATA\Programs") | Where-Object { $_ }
    foreach ($base in $bases) {
        $candidate = Join-Path $base 'Inno Setup 6\ISCC.exe'
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    if (Test-Path -LiteralPath 'C:\provision\inno.exe') {
        Write-Host 'Installing Inno Setup 6 from C:\provision\inno.exe...'
        $p = Start-Process -FilePath 'C:\provision\inno.exe' -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw "Inno Setup installer failed with exit code $($p.ExitCode)" }
        foreach ($base in $bases) {
            $candidate = Join-Path $base 'Inno Setup 6\ISCC.exe'
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
    }
    throw 'Inno Setup 6 (ISCC.exe) not found'
}

$expectedCpu = if ($Target -eq 'win32-arm64') { 'aarch64' } else { 'x86_64' }
$expectedMachine = if ($Target -eq 'win32-arm64') { 0xAA64 } else { 0x8664 }
$nativeCpu = Get-NativeCpu
if ($nativeCpu -ne $expectedCpu) {
    throw "Windows guest architecture mismatch: host is $nativeCpu, target requires $expectedCpu"
}

$base = "kcode-$Version-windows-$expectedCpu"
$zipPath = Join-Path $WorkDir "$base.zip"
if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
    throw "Missing staged ZIP: $zipPath"
}

$actualZipHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actualZipHash -ne $ZipSha256.ToLowerInvariant()) {
    throw "ZIP SHA-256 mismatch: got $actualZipHash, expected $ZipSha256"
}
Write-Host "PASS: staged ZIP SHA-256 verified ($actualZipHash)"

$stageDir = Join-Path $WorkDir "stage\$base"
if (Test-Path -LiteralPath $stageDir) { Remove-Item -LiteralPath $stageDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stageDir | Out-Null

Write-Host "Extracting staged ZIP with tar.exe..."
& tar.exe -xf $zipPath -C $stageDir
if ($LASTEXITCODE -ne 0) {
    throw "tar.exe failed to unpack $zipPath (exit $LASTEXITCODE)"
}

$uiExe = Join-Path $stageDir 'kcode.exe'
$engineExe = Join-Path $stageDir "beta\$Version\engine\kcode.exe"
$manifestPath = Join-Path $stageDir "beta\$Version\package-manifest.json"
foreach ($required in @($uiExe, $engineExe, $manifestPath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Extracted ZIP missing required file: $required"
    }
}

foreach ($bin in @($uiExe, $engineExe)) {
    $machine = Get-PeMachine $bin
    if ($machine -ne $expectedMachine) {
        throw ("PE machine mismatch for {0}: got 0x{1:X4}, expected 0x{2:X4}" -f $bin, $machine, $expectedMachine)
    }
}
Write-Host ("PASS: native PE machine 0x{0:X4} verified on kcode.exe and engine\kcode.exe" -f $expectedMachine)

Write-Host "Probing portable kcode.exe and engine\kcode.exe versions and builtins digest..."
$uiVer = Invoke-Probe $uiExe '--version' 120000
if ($uiVer.ExitCode -ne 0 -or $uiVer.StdOut -ne "kcode $Version") {
    throw "Portable kcode.exe --version failed: exit=$($uiVer.ExitCode) out='$($uiVer.StdOut)' err='$($uiVer.StdErr)'"
}
$engVer = Invoke-Probe $engineExe '--version' 120000
if ($engVer.ExitCode -ne 0 -or $engVer.StdOut -ne "kcode $Version") {
    throw "Portable engine\kcode.exe --version failed: exit=$($engVer.ExitCode) out='$($engVer.StdOut)' err='$($engVer.StdErr)'"
}
$engDigest = Invoke-Probe $engineExe '--builtin-plugins-digest' 120000
$stagedDigest = Get-StagedBuiltinsDigest $manifestPath
if ($engDigest.ExitCode -ne 0 -or $engDigest.StdOut -ne $stagedDigest) {
    throw "Built-in plugins digest mismatch: engine='$($engDigest.StdOut)' manifest='$stagedDigest'"
}
Write-Host "Running portable kcode.exe --verify-package..."
$vp = Start-Process -FilePath $uiExe -ArgumentList '--verify-package' -NoNewWindow -PassThru
$vpHandle = $vp.Handle
if (-not $vp.WaitForExit(900000)) {
    try { $vp.Kill() } catch {}
    throw "Timed out running portable $uiExe --verify-package"
}
if ($vp.ExitCode -ne 0) {
    throw "Portable kcode.exe --verify-package failed: exit=$($vp.ExitCode)"
}
Write-Host "PASS: portable kcode.exe --version, engine --version, --builtin-plugins-digest, --verify-package"

$iscc = Find-OrInstallInnoSetup
$distLocal = Join-Path $WorkDir 'dist-local'
New-Item -ItemType Directory -Force -Path $distLocal | Out-Null
$issPath = Join-Path $WorkDir 'dist\windows\kcode.iss'
if (-not (Test-Path -LiteralPath $issPath -PathType Leaf)) {
    throw "Missing Inno Setup script: $issPath"
}

Write-Host "Compiling installer with $iscc..."
& $iscc /Qp "/DAppVersion=$Version" "/DArch=$expectedCpu" /DZgx=1 "/DFileVersion=$Version" `
    "/DPackageDir=$stageDir" "/DOutputDir=$distLocal" $issPath
if ($LASTEXITCODE -ne 0) {
    throw "ISCC failed with exit code $LASTEXITCODE"
}

$setupName = "$base-setup.exe"
$setupPath = Join-Path $distLocal $setupName
if (-not (Test-Path -LiteralPath $setupPath -PathType Leaf)) {
    throw "Expected installer not created: $setupPath"
}
Write-Host "PASS: built Inno Setup installer $setupName"

$testScript = Join-Path $WorkDir 'scripts\test-windows-installer.ps1'
& powershell -NoProfile -ExecutionPolicy Bypass -File $testScript -Setup $setupPath -LocalCandidate -Force
if ($LASTEXITCODE -ne 0) {
    throw "test-windows-installer.ps1 failed with exit code $LASTEXITCODE"
}

Copy-Item -LiteralPath $zipPath -Destination (Join-Path $distLocal "$base.zip") -Force
$zipHash = (Get-FileHash -LiteralPath (Join-Path $distLocal "$base.zip") -Algorithm SHA256).Hash.ToLowerInvariant()
$setupHash = (Get-FileHash -LiteralPath $setupPath -Algorithm SHA256).Hash.ToLowerInvariant()
$sumsContent = "$zipHash  $base.zip`n$setupHash  $setupName`n"
$utf8NoBom = New-Object Text.UTF8Encoding($false)
[IO.File]::WriteAllText((Join-Path $distLocal "SHA256SUMS-$Target.txt"), $sumsContent, $utf8NoBom)

Write-Host "PASS: Windows $Target full build and installer verification complete"
