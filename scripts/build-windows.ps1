param(
    [string]$Python = 'py.exe',
    [string]$BuildDirectory = ''
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
if (-not $BuildDirectory) { $BuildDirectory = Join-Path $repo '.build/windows' }
$buildPath = (New-Item -ItemType Directory -Path $BuildDirectory -Force).FullName
$runtime = @()
if ($Python -eq 'py.exe') { $runtime = @('-3.12') }
$dist = (New-Item -ItemType Directory -Path (Join-Path $repo 'dist') -Force).FullName
$worker = Join-Path $repo 'desktop/device_worker.py'
$icon = Join-Path $repo 'assets/RoutePilot.ico'
$binaryStage = Join-Path $buildPath 'bin'
Push-Location $repo
try {
    & $Python @runtime -m unittest discover -s tests -v
    if ($LASTEXITCODE -ne 0) { throw 'Windows tests failed.' }
    & $Python @runtime -m PyInstaller --noconfirm --clean --onefile --windowed --name RoutePilot-Windows `
        --paths $repo --icon $icon --add-data "${worker}:desktop" --add-data "${icon}:assets" `
        --distpath $binaryStage --workpath $buildPath --specpath $buildPath desktop/app.py
    if ($LASTEXITCODE -ne 0) { throw 'PyInstaller failed.' }
    $app = Join-Path $binaryStage 'RoutePilot-Windows.exe'
    $marker = Join-Path $buildPath 'window-smoke.txt'
    if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker }
    $proc = Start-Process -FilePath $app -ArgumentList "--smoke-test `"$marker`"" -WindowStyle Hidden -Wait -PassThru
    if ($proc.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $marker) -or (Get-Content -LiteralPath $marker -Raw) -ne 'RoutePilot') {
        throw 'Packaged Windows window failed its smoke check.'
    }
    Copy-Item -LiteralPath $app -Destination $dist -Force
    $stage = (New-Item -ItemType Directory -Path (Join-Path $buildPath 'bundle') -Force).FullName
    $bundleFiles = @($app, 'scripts/Windows-Setup.cmd', 'scripts/Windows-Setup.ps1', 'desktop/requirements.lock',
        'docs/INSTALLATION.md', 'docs/TROUBLESHOOTING.md', 'docs/BUILDING.md', 'docs/DEVICE_TESTING.md', 'docs/RoutePilot-Loopback.yaml',
        'LICENSE', 'THIRD_PARTY_NOTICES.md',
        'docs/CPYTHON_LICENSE.txt', 'docs/PYINSTALLER_LICENSE.txt', 'docs/TCL_LICENSE.txt', 'docs/TK_LICENSE.txt')
    Copy-Item $bundleFiles -Destination $stage -Force
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath (Join-Path $dist 'RoutePilot-Windows.zip') -Force
} finally { Pop-Location }
