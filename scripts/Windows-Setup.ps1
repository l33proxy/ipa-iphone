# RoutePilot's one-time USB runtime setup. Run after installing Apple's device driver.
param(
    [string]$InstallDirectory = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'RoutePilot'),
    [string]$Python = ''
)
$ErrorActionPreference = 'Stop'

function Find-InstalledPython {
    param([string]$Tool, [string[]]$ToolArguments)

    $command = Get-Command $Tool -CommandType Application -ErrorAction SilentlyContinue
    if (-not $command) { return }

    # Windows PowerShell 5.1 reports a failing discovery command's stderr as an error record.
    $ErrorActionPreference = 'SilentlyContinue'
    $result = & $command.Source @ToolArguments 2>$null
    if ($LASTEXITCODE -eq 0 -and $result) {
        $result | Select-Object -Last 1
    }
}

$runtimeRoot = $InstallDirectory
$runtimePath = Join-Path $runtimeRoot 'runtime'
$runtimePython = Join-Path $runtimePath 'Scripts/python.exe'
$lockFile = Join-Path $PSScriptRoot 'requirements.lock'
if (-not (Test-Path -LiteralPath $lockFile)) {
    $lockFile = Join-Path $PSScriptRoot '../desktop/requirements.lock'
}
if (-not (Test-Path -LiteralPath $lockFile)) { throw 'Extract the complete RoutePilot Windows ZIP first.' }

if (-not (Test-Path -LiteralPath $runtimePython)) {
    if (-not $Python) {
        $Python = Find-InstalledPython -Tool 'py.exe' -ToolArguments @('-3.12', '-c', 'import sys; print(sys.executable)')
    }
    if (-not $Python) {
        $Python = Find-InstalledPython -Tool 'uv.exe' -ToolArguments @('python', 'find', '--no-project', '--no-python-downloads', '3.12')
    }
    if (-not $Python -or -not (Test-Path -LiteralPath $Python)) {
        throw 'Install Python 3.12 (64-bit) from python.org with the Python launcher, then retry.'
    }
    & $Python -m venv $runtimePath
    if ($LASTEXITCODE -ne 0) { throw 'Install Python 3.12 (64-bit) and retry.' }
}
& $runtimePython -c "import struct,sys; sys.exit(sys.version_info[:2] != (3,12) or struct.calcsize('P') != 8)"
if ($LASTEXITCODE -ne 0) { throw 'RoutePilot requires the x64 Python 3.12 runtime.' }
& $runtimePython -m pip install --disable-pip-version-check --only-binary=:all: --require-hashes -r $lockFile
if ($LASTEXITCODE -ne 0) { throw 'Could not install the verified USB runtime. Check internet access and retry.' }

$pairTool = Join-Path $runtimeRoot 'idevice_pair.exe'
$expected = 'B5788AD4761A73408BC237354FC3B9D9DA114DB8B3C770570584E5351E5AC129'
if (-not (Test-Path -LiteralPath $pairTool) -or (Get-FileHash -LiteralPath $pairTool).Hash -ne $expected) {
    $staged = Join-Path $runtimeRoot 'idevice_pair.download'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/jkcoxson/idevice_pair/releases/download/v1.2.0/idevice_pair--windows-x86_64.exe' -OutFile $staged
    if ((Get-FileHash -LiteralPath $staged).Hash -ne $expected) {
        Remove-Item -LiteralPath $staged
        throw 'idevice_pair failed its SHA-256 check.'
    }
    Move-Item -LiteralPath $staged -Destination $pairTool -Force
    Unblock-File -LiteralPath $pairTool
}
Write-Host 'RoutePilot USB runtime and pairing utility installed. Open RoutePilot-Windows.exe.'
