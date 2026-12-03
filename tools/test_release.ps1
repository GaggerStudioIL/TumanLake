param(
    [Parameter(Mandatory = $true)][string]$GodotPath,
    [switch]$Render
)

$ErrorActionPreference = 'Stop'
$releaseProjectRoot = Split-Path -Parent $PSScriptRoot
$releaseArtifacts = Join-Path $releaseProjectRoot 'build\release-review'
New-Item -ItemType Directory -Path $releaseArtifacts -Force | Out-Null
$releaseProfile = 'release_suite_' + (Get-Date -Format 'yyyyMMddHHmmssfff')
$releaseOutput = Join-Path $releaseArtifacts 'regression-output.log'
$releaseArguments = @('--path', $releaseProjectRoot, '--script', 'res://tests/release_regression.gd', '--log-file', (Join-Path $releaseArtifacts 'regression-engine.log'))
if ($Render) {
    $releaseArguments += @('--rendering-method', 'gl_compatibility', '--rendering-driver', 'opengl3', '--resolution', '960x540')
} else {
    $releaseArguments += '--headless'
}
$releaseArguments += @('--', ('--test-profile=' + $releaseProfile))
& $GodotPath @releaseArguments *> $releaseOutput
$releaseExitCode = $LASTEXITCODE
$releaseScriptErrors = Select-String -LiteralPath $releaseOutput -Pattern 'SCRIPT ERROR|ERROR: REGRESSION:'
$releaseCaseDirectory = Join-Path $releaseProjectRoot ('build\regression-saves\' + $releaseProfile + '\cases')
$releaseReport = Join-Path $releaseCaseDirectory 'report.txt'
if (Test-Path -LiteralPath $releaseReport) {
    Copy-Item -LiteralPath $releaseReport -Destination (Join-Path $releaseArtifacts 'regression-report.txt')
    Get-Content -LiteralPath $releaseReport
}
if ($releaseExitCode -ne 0 -or $releaseScriptErrors -or -not (Test-Path -LiteralPath $releaseReport)) {
    $releaseScriptErrors | ForEach-Object { Write-Output $_.Line }
    Write-Output ('Regression failed. Log: ' + $releaseOutput)
    exit 1
}
if ($Render) {
    Get-ChildItem -LiteralPath $releaseCaseDirectory -Filter '*.png' | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $releaseArtifacts $_.Name)
    }
}
Write-Output ('Artifacts: ' + $releaseArtifacts)
