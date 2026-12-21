#powershell -ExecutionPolicy ByPass -File build.ps1
# SPDX-FileCopyrightText: Estonian Information System Authority
# SPDX-License-Identifier: LGPL-2.1-or-later
param(
   [string]$path = $PSScriptRoot,
   [string]$build_number = $(if ($null -eq $env:BUILD_NUMBER) {"0"} else {$env:BUILD_NUMBER}),
   [string]$msiversion = (Get-Date -Format "%y.%M.%d.$build_number"),
   [string]$filename = "Open-EID-$msiversion$env:VER_SUFFIX",
   # Each payload is a file path or a wildcard pattern that must match exactly one file
   [string]$updater_x64 = "ID-Updater*x64.msi",
   [string]$updater_arm64 = "ID-Updater*arm64.msi",
   [string]$qdigidoc4_x64 = "Digidoc4*x64.msi",
   [string]$qdigidoc4_arm64 = "Digidoc4*arm64.msi",
   [string]$webeid_x64 = "web-eid*x64.msi",
   [string]$webeid_arm64 = "web-eid*arm64.msi",
   [string]$idemia = "idplug-classic-*-Estonia_64bit.msi",
   [string]$thales_x64 = "SmartCard_Client_64*.msi",
   [string]$thales_arm64 = "SmartCard_Client_arm64*.msi",
   [string]$certdel_x64 = "CertDelApp_64*.msi",
   [string]$certdel_arm64 = "CertDelApp_arm64*.msi",
   [string]$sign = $null
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Runs a native command and stops the build if it returns a non-zero exit code
Function Invoke-Native {
    $command = $args[0]
    $arguments = @(if ($args.Count -gt 1) { $args[1..($args.Count - 1)] })
    & $command @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "'$command $arguments' failed with exit code $LASTEXITCODE"
    }
}

Function Resolve-Payload([string]$name, [string]$pattern) {
    if (Test-Path -LiteralPath $pattern -PathType Leaf) {
        return (Get-Item -LiteralPath $pattern).FullName
    }
    $found = @(Get-ChildItem -Path $pattern -File -ErrorAction SilentlyContinue)
    if ($found.Count -ne 1) {
        $list = ($found | ForEach-Object { $_.Name }) -join ', '
        throw "${name}: expected exactly one file matching '$pattern', found $($found.Count) $list"
    }
    return $found[0].FullName
}

Function Sign($filename) {
    Invoke-Native signtool.exe sign /a /v /s MY /n "$sign" /fd SHA256 /du https://installer.id.ee `
        /tr http://timestamp.digicert.com /td SHA256 "$filename"
    # /tw: a missing timestamp is reported as a warning, exit code 2, which also stops the build
    Invoke-Native signtool.exe verify /pa /all /tw /v "$filename"
}

$updater_x64 = Resolve-Payload "updater_x64" $updater_x64
$updater_arm64 = Resolve-Payload "updater_arm64" $updater_arm64
$qdigidoc4_x64 = Resolve-Payload "qdigidoc4_x64" $qdigidoc4_x64
$qdigidoc4_arm64 = Resolve-Payload "qdigidoc4_arm64" $qdigidoc4_arm64
$webeid_x64 = Resolve-Payload "webeid_x64" $webeid_x64
$webeid_arm64 = Resolve-Payload "webeid_arm64" $webeid_arm64
$idemia = Resolve-Payload "idemia" $idemia
$thales_x64 = Resolve-Payload "thales_x64" $thales_x64
$thales_arm64 = Resolve-Payload "thales_arm64" $thales_arm64
$certdel_x64 = Resolve-Payload "certdel_x64" $certdel_x64
$certdel_arm64 = Resolve-Payload "certdel_arm64" $certdel_arm64

# Never package or sign leftovers from an earlier run
Remove-Item -Force -ErrorAction SilentlyContinue "metainfo.msi", "$filename.exe", "$filename.engine.exe"

Invoke-Native wix build -nologo "$path\metainfo.wxs" -d "MSI_VERSION=$msiversion" -out metainfo.msi
if($sign) {
    Sign("metainfo.msi")
}
Invoke-Native wix build -nologo -ext WixToolset.BootstrapperApplications.wixext -ext WixToolset.Util.wixext "$path\bootstrapper.wxs" `
    -out "$filename.exe" -d "MSI_VERSION=$msiversion" -d "path=$path" -d "idemia=$idemia" `
    -d "thales_x64=$thales_x64" -d "thales_arm64=$thales_arm64" -d "certdel_x64=$certdel_x64" -d "certdel_arm64=$certdel_arm64" `
    -d "webeid_x64=$webeid_x64" -d "qdigidoc4_x64=$qdigidoc4_x64"  -d "updater_x64=$updater_x64" `
    -d "webeid_arm64=$webeid_arm64" -d "qdigidoc4_arm64=$qdigidoc4_arm64" -d "updater_arm64=$updater_arm64"
if($sign) {
    try {
        Invoke-Native wix burn detach -nologo "$filename.exe" -engine "$filename.engine.exe"
        Sign("$filename.engine.exe")
        Invoke-Native wix burn reattach -nologo "$filename.exe" -engine "$filename.engine.exe" -o "$filename.exe"
        Sign("$filename.exe")
    } finally {
        Remove-Item -Force -ErrorAction SilentlyContinue "$filename.engine.exe"
    }
}
