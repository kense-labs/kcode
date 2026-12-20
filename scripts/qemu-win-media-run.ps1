# Entry script placed at the root of the FAT32 KBUILD USB transfer disk (::pkg.ps1).
# Runs inside the interactive desktop session of a local Windows 11 QEMU guest.
$ErrorActionPreference = 'Stop'
$media = $PSScriptRoot
$log = Join-Path $media 'build.log'
Start-Transcript -Path $log -Append
try {
    if (Test-Path -LiteralPath (Join-Path $media 'passed.txt')) {
        Remove-Item -LiteralPath (Join-Path $media 'passed.txt') -Force
    }
    $meta = @{}
    foreach ($line in (Get-Content -LiteralPath (Join-Path $media 'job.txt'))) {
        if ($line -match '^([^=]+)=(.*)$') { $meta[$Matches[1].Trim()] = $Matches[2].Trim() }
    }
    $target = $meta['target']
    $version = $meta['version']
    $cpu = $meta['cpu']
    $zip = $meta['zip']
    $zipSha = $meta['zip_sha256']

    $work = "C:\KCode-$cpu-" + [guid]::NewGuid().ToString('N').Substring(0, 8)
    New-Item -ItemType Directory -Force -Path "$work\dist\windows", "$work\scripts" | Out-Null
    Copy-Item -LiteralPath (Join-Path $media $zip) -Destination (Join-Path $work $zip) -Force
    Copy-Item -LiteralPath (Join-Path $media 'kcode.iss') -Destination "$work\dist\windows\kcode.iss" -Force
    Copy-Item -LiteralPath (Join-Path $media 'kcode.ico') -Destination "$work\dist\windows\kcode.ico" -Force
    Copy-Item -LiteralPath (Join-Path $media 'guest.ps1') -Destination "$work\scripts\qemu-windows-guest.ps1" -Force
    Copy-Item -LiteralPath (Join-Path $media 'test.ps1') -Destination "$work\scripts\test-windows-installer.ps1" -Force

    & powershell -NoProfile -ExecutionPolicy Bypass -File "$work\scripts\qemu-windows-guest.ps1" `
        -Target $target -Version $version -ZipSha256 $zipSha -WorkDir $work
    if ($LASTEXITCODE -ne 0) { throw "qemu-windows-guest.ps1 failed with exit code $LASTEXITCODE" }

    $setupName = "kcode-$version-windows-$cpu-setup.exe"
    $setupSrc = Join-Path $work "dist-local\$setupName"
    Copy-Item -LiteralPath $setupSrc -Destination (Join-Path $media $setupName) -Force
    $setupHash = (Get-FileHash -LiteralPath (Join-Path $media $setupName) -Algorithm SHA256).Hash.ToLowerInvariant()
    $utf8NoBom = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText((Join-Path $media 'passed.txt'), "$setupHash`n", $utf8NoBom)
    Write-Host "KCODE_WIN_MEDIA_PASS $setupHash"
} catch {
    Write-Host $_.Exception.Message
    Write-Host $_.ScriptStackTrace
    Write-Host "KCODE_WIN_MEDIA_FAIL"
    exit 1
} finally {
    Stop-Transcript
}
