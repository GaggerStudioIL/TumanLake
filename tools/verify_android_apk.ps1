param(
    [Parameter(Mandatory = $true)][string]$ApkPath,
    [Parameter(Mandatory = $true)][string]$PreviousApkPath,
    [string]$BuildToolsPath = "$env:LOCALAPPDATA/Android/Sdk/build-tools/35.0.1",
    [string]$ResourceManifest = 'build/stability-review/required-resources.json',
    [string]$ExpectedVersion = '0.1.0-beta.8',
    [int]$ExpectedVersionCode = 552
)

$ErrorActionPreference = 'Stop'
$betaRoot = Split-Path -Parent $PSScriptRoot
$betaApk = (Resolve-Path -LiteralPath $ApkPath).Path
$betaPrevious = (Resolve-Path -LiteralPath $PreviousApkPath).Path
$betaAapt = Join-Path $BuildToolsPath 'aapt2.exe'
$betaSigner = Join-Path $BuildToolsPath 'apksigner.bat'
$betaAlign = Join-Path $BuildToolsPath 'zipalign.exe'

function Get-VerifiedCertificate([string]$Path) {
    $certificateOutput = & $betaSigner verify --verbose --print-certs $Path 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw 'APK signature verification failed' }
    $certificateMatch = [regex]::Match($certificateOutput, 'certificate SHA-256 digest: ([0-9a-fA-F]+)')
    if (-not $certificateMatch.Success) { throw 'No verified signer certificate fingerprint' }
    return $certificateMatch.Groups[1].Value.ToLowerInvariant()
}

$betaCertificate = Get-VerifiedCertificate $betaApk
$betaOldCertificate = Get-VerifiedCertificate $betaPrevious
if ($betaCertificate -ne $betaOldCertificate) { throw 'Signing certificate differs from the previous APK; update compatibility is not preserved' }
$betaBadging = & $betaAapt dump badging $betaApk 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) { throw 'APK metadata validation failed' }
$betaOldBadging = & $betaAapt dump badging $betaPrevious 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) { throw 'Previous APK metadata could not be read' }
$betaPackagePattern = "package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'"
$betaPackage = [regex]::Match($betaBadging, $betaPackagePattern)
$betaOldPackage = [regex]::Match($betaOldBadging, $betaPackagePattern)
if (-not $betaPackage.Success -or -not $betaOldPackage.Success) { throw 'Package metadata missing' }
if ($betaPackage.Groups[1].Value -ne 'com.tumanlake.game' -or $betaPackage.Groups[1].Value -ne $betaOldPackage.Groups[1].Value) { throw 'Package ID changed' }
if ($betaPackage.Groups[3].Value -ne $ExpectedVersion -or [int]$betaPackage.Groups[2].Value -ne $ExpectedVersionCode) { throw 'Unexpected APK version' }
if ($ExpectedVersionCode -le [int]$betaOldPackage.Groups[2].Value) { throw 'Version code does not allow an upgrade' }
if ($betaBadging -match '(?m)^application-debuggable') { throw 'Stability candidate must use the release export template' }
& $betaAlign -c -P 16 4 $betaApk
if ($LASTEXITCODE -ne 0) { throw 'APK ZIP alignment failed' }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$betaArchive = [IO.Compression.ZipFile]::OpenRead($betaApk)
$betaMissing = [Collections.Generic.List[string]]::new()
$betaManifest = Get-Content -LiteralPath $ResourceManifest -Raw | ConvertFrom-Json
try {
    foreach ($abi in @('armeabi-v7a', 'arm64-v8a')) {
        if ($null -eq $betaArchive.GetEntry("lib/$abi/libgodot_android.so")) { throw "Missing Android runtime ABI: $abi" }
    }
    foreach ($icon in @('icon.xml', 'themed_icon.xml')) {
        if ($null -eq $betaArchive.GetEntry("res/mipmap-anydpi-v26/$icon")) { throw "Missing adaptive icon resource: $icon" }
    }
    foreach ($source in $betaManifest.required) {
        $resourceEntry = 'assets/' + $source.Substring('res://'.Length)
        if ($null -ne $betaArchive.GetEntry($resourceEntry)) { continue }
        $metadata = $betaArchive.GetEntry($resourceEntry + '.remap')
        if ($null -eq $metadata) { $metadata = $betaArchive.GetEntry($resourceEntry + '.import') }
        $resolved = $false
        if ($null -ne $metadata) {
            $reader = [IO.StreamReader]::new($metadata.Open())
            try { $metadataText = $reader.ReadToEnd() } finally { $reader.Dispose() }
            foreach ($remap in [regex]::Matches($metadataText, '(?m)^path(?:\.[^=]+)?="res://([^"\r\n]+)"')) {
                if ($null -ne $betaArchive.GetEntry('assets/' + $remap.Groups[1].Value)) { $resolved = $true }
            }
        }
        if (-not $resolved) { $betaMissing.Add($source) }
    }
    if ($betaMissing.Count -gt 0) { throw ('Required exported resources missing: ' + ($betaMissing -join ', ')) }
    $betaForbidden = $betaArchive.Entries | Where-Object FullName -Match '^assets/(tests|tools|docs|build|saves)/'
    if ($betaForbidden) { throw 'Source-only directories leaked into the APK' }
} finally {
    $betaArchive.Dispose()
}

$betaReport = [ordered]@{
    package_id = $betaPackage.Groups[1].Value
    version = $ExpectedVersion
    version_code = $ExpectedVersionCode
    release_template = $true
    certificate_sha256 = $betaCertificate
    previous_certificate_matches = $true
    zip_alignment_16k = $true
    verified_resource_count = @($betaManifest.required).Count
    bytes = (Get-Item -LiteralPath $betaApk).Length
    apk_sha256 = (Get-FileHash -LiteralPath $betaApk -Algorithm SHA256).Hash
    device_tested = $false
}
$betaReportPath = Join-Path $betaRoot 'build/stability-review/apk-verification.json'
$betaReport | ConvertTo-Json | Set-Content -LiteralPath $betaReportPath -Encoding utf8
$betaReport | ConvertTo-Json
