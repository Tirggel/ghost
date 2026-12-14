<#
.SYNOPSIS
    Ghost Cross-Platform Installer for Windows (Release & Source).
.DESCRIPTION
    Installs missing Windows runtime dependencies (Microsoft Visual C++ 2015-2022
    Redistributable x64, FFmpeg), ObjectBox 6.0.0-rc native DLL, Python 3.10-3.13
    virtual environment + requirements, and downloads System-1 / voice models
    from Google Drive into scripts\models\.
#>

[CmdletBinding()]
param(
    [switch]$SkipSystemDeps,
    [switch]$SkipSystem1,
    [switch]$Force,
    [switch]$Start,
    [switch]$Help
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if ($Help) {
    Write-Host @"
Ghost Windows Installer

Usage:
  powershell -ExecutionPolicy Bypass -File .\install.ps1 [options]

Options:
  -SkipSystemDeps   Skip VC++ Redistributable and FFmpeg checks/installs
  -SkipSystem1      Skip downloading System-1 / voice models
  -Force            Re-download ObjectBox and System-1 models even if present
  -Start            Launch Ghost after installation completes
  -Help             Show this help message

Environment variables:
  GHOST_SYSTEM1_MODEL_URL   Optional direct URL override for ghost_system1_int8.onnx
"@
    exit 0
}

$ObjectBoxVersion = "6.0.0-rc"
$GDriveModelsUrl = "https://drive.google.com/drive/folders/1DcD1mZ6AsOcS8GClzL-eivzxu09XyECi"
$ScriptDir = $PSScriptRoot
if (-not $ScriptDir) { $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }

function Resolve-GhostRoot {
    if ((Test-Path (Join-Path $ScriptDir "ghost.exe")) -or (Test-Path (Join-Path $ScriptDir "ghost_acp.exe"))) {
        return @{ Mode = "release"; Root = $ScriptDir }
    }
    if (Test-Path (Join-Path $ScriptDir "pubspec.yaml")) {
        return @{ Mode = "source"; Root = $ScriptDir }
    }
    $repoCandidate = [System.IO.Path]::GetFullPath((Join-Path $ScriptDir "..\..\.."))
    if (Test-Path (Join-Path $repoCandidate "pubspec.yaml")) {
        return @{ Mode = "source"; Root = $repoCandidate }
    }
    $cwd = (Get-Location).Path
    if ((Test-Path (Join-Path $cwd "ghost.exe")) -or (Test-Path (Join-Path $cwd "ghost_acp.exe"))) {
        return @{ Mode = "release"; Root = $cwd }
    }
    if (Test-Path (Join-Path $cwd "pubspec.yaml")) {
        return @{ Mode = "source"; Root = $cwd }
    }
    throw "Could not detect Ghost release bundle (ghost.exe) or source repository (pubspec.yaml)."
}

function Write-Step([string]$Msg) {
    Write-Host ""
    Write-Host "==> $Msg" -ForegroundColor Cyan
}

function Write-Info([string]$Msg) {
    Write-Host "    $Msg"
}

function Write-WarnMsg([string]$Msg) {
    Write-Warning $Msg
}

function Refresh-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $combined = @($machinePath, $userPath) | Where-Object { $_ }
    $env:Path = ($combined -join ";")
}

function Test-VcRedistInstalled {
    $sys32 = Join-Path $env:SystemRoot "System32"
    $dlls = @("vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll")
    foreach ($dll in $dlls) {
        if (-not (Test-Path (Join-Path $sys32 $dll))) {
            return $false
        }
    }
    try {
        $reg = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64" -ErrorAction SilentlyContinue
        if ($reg -and $reg.Installed -eq 1 -and $reg.Major -ge 14) {
            return $true
        }
    } catch {}
    # If all 3 runtime DLLs exist in System32, treat as present
    return $true
}

function Install-VcRedist {
    Write-Step "Checking Microsoft Visual C++ 2015-2022 Redistributable (x64)"
    if ((Test-VcRedistInstalled) -and -not $Force) {
        Write-Info "Visual C++ Runtime DLLs (vcruntime140 / msvcp140) already installed."
        return
    }

    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Info "Installing Microsoft.VCRedist.2015+.x64 via winget..."
        & $winget.Source install --id Microsoft.VCRedist.2015+.x64 --accept-package-agreements --accept-source-agreements --silent | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-VcRedistInstalled)) {
            Write-Info "Visual C++ Redistributable installed via winget."
            return
        }
    }

    $vcUrl = "https://aka.ms/vs/17/release/vc_redist.x64.exe"
    $vcExe = Join-Path $env:TEMP "ghost_vc_redist.x64.exe"
    Write-Info "Downloading Visual C++ Redistributable from $vcUrl ..."
    Invoke-WebRequest -Uri $vcUrl -OutFile $vcExe -UseBasicParsing
    Write-Info "Running vc_redist.x64.exe (UAC confirmation may appear)..."
    $proc = Start-Process -FilePath $vcExe -ArgumentList "/install", "/passive", "/norestart" -Wait -PassThru
    Remove-Item -Path $vcExe -Force -ErrorAction SilentlyContinue
    if ($proc.ExitCode -notin @(0, 1638, 3010)) {
        throw "vc_redist.x64.exe exited with code $($proc.ExitCode)."
    }
    Write-Info "Visual C++ Redistributable installed (exit code $($proc.ExitCode))."
}

function Ensure-Ffmpeg {
    Write-Step "Checking FFmpeg (used for TTS/audio processing)"
    if (Get-Command ffmpeg -ErrorAction SilentlyContinue) {
        Write-Info "FFmpeg already installed."
        return
    }
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Info "Installing FFmpeg (Gyan.FFmpeg) via winget..."
        & $winget.Source install --id Gyan.FFmpeg --accept-package-agreements --accept-source-agreements --silent | Out-Null
        Refresh-SessionPath
        if (Get-Command ffmpeg -ErrorAction SilentlyContinue) {
            Write-Info "FFmpeg installed successfully."
            return
        }
    }
    Write-WarnMsg "FFmpeg could not be installed automatically. Channel TTS will fall back to WAV unless FFmpeg is installed on PATH."
}

function Install-ObjectBox([string]$GhostRoot, [string]$Mode) {
    Write-Step "Checking ObjectBox native library (v$ObjectBoxVersion)"
    $targetDll = if ($Mode -eq "release") {
        Join-Path $GhostRoot "objectbox.dll"
    } else {
        Join-Path $GhostRoot "lib\objectbox.dll"
    }

    if ((Test-Path $targetDll) -and -not $Force) {
        Write-Info "ObjectBox native library found at $targetDll"
        return
    }

    $targetDir = Split-Path -Parent $targetDll
    if (-not (Test-Path $targetDir)) {
        New-Item -ItemType Directory -Force -Path $targetDir | Out-Null
    }

    $url = "https://github.com/objectbox/objectbox-c/releases/download/v$ObjectBoxVersion/objectbox-windows-x64.zip"
    $destZip = Join-Path $env:TEMP "ghost_objectbox.zip"
    $tempExtract = Join-Path $env:TEMP "ghost_temp_obx"
    if (Test-Path $tempExtract) { Remove-Item -Path $tempExtract -Recurse -Force }

    Write-Info "Downloading $url ..."
    Invoke-WebRequest -Uri $url -OutFile $destZip -UseBasicParsing
    Expand-Archive -Path $destZip -DestinationPath $tempExtract -Force
    $extractedDll = Join-Path $tempExtract "lib\objectbox.dll"
    if (-not (Test-Path $extractedDll)) {
        throw "objectbox.dll not found inside downloaded archive."
    }
    Copy-Item -Path $extractedDll -Destination $targetDll -Force
    Remove-Item -Path $destZip -Force -ErrorAction SilentlyContinue
    Remove-Item -Path $tempExtract -Recurse -Force -ErrorAction SilentlyContinue
    Write-Info "Installed ObjectBox native library to $targetDll"
}

function Test-CompatiblePython([string]$PythonExe) {
    if (-not $PythonExe) { return $false }
    if ($PythonExe -like "*\WindowsApps\*") { return $false }
    if (-not (Test-Path $PythonExe)) { return $false }
    try {
        & $PythonExe -c "import sys; raise SystemExit(0 if (3,10) <= sys.version_info[:2] <= (3,13) else 1)" *> $null
        return ($LASTEXITCODE -eq 0)
    } catch {
        return $false
    }
}

function Find-CompatiblePython([string]$VenvPython) {
    if (Test-CompatiblePython $VenvPython) { return $VenvPython }

    # Check Windows py launcher for Python 3.11 -> 3.13 -> 3.10
    $pyLauncher = Get-Command py -ErrorAction SilentlyContinue
    if ($pyLauncher) {
        foreach ($ver in @("-3.11", "-3.12", "-3.13", "-3.10")) {
            try {
                $exe = & $pyLauncher.Source $ver -c "import sys; print(sys.executable)" 2>$null
                if ($LASTEXITCODE -eq 0 -and $exe) {
                    $exe = $exe.Trim()
                    if (Test-CompatiblePython $exe) { return $exe }
                }
            } catch {}
        }
    }

    # Check PATH executables (filtering WindowsApps Microsoft Store stub)
    foreach ($cmdName in @("python3.11", "python3.12", "python3.13", "python3.10", "python", "python3")) {
        $cmds = Get-Command $cmdName -All -ErrorAction SilentlyContinue
        foreach ($c in $cmds) {
            if (Test-CompatiblePython $c.Source) { return $c.Source }
        }
    }

    # Check standard per-user / system install directories
    $knownPaths = @(
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python311\python.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python312\python.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python313\python.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python310\python.exe"),
        "C:\Python311\python.exe",
        "C:\Python312\python.exe",
        "C:\Python313\python.exe",
        (Join-Path $env:ProgramFiles "Python311\python.exe"),
        (Join-Path $env:ProgramFiles "Python312\python.exe")
    )
    foreach ($p in $knownPaths) {
        if (Test-CompatiblePython $p) { return $p }
    }

    return $null
}

function Ensure-Python311([string]$VenvPython) {
    $found = Find-CompatiblePython $VenvPython
    if ($found) { return $found }

    Write-Info "No Python 3.10-3.13 installation found. Installing Python 3.11 (required for onnxruntime)..."
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        & $winget.Source install --id Python.Python.3.11 --accept-package-agreements --accept-source-agreements --silent | Out-Null
        Refresh-SessionPath
        $found = Find-CompatiblePython $VenvPython
        if ($found) { return $found }
    }

    $pyUrl = "https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe"
    $pyExe = Join-Path $env:TEMP "ghost_python-3.11.9-amd64.exe"
    Write-Info "Downloading Python 3.11.9 installer from $pyUrl ..."
    Invoke-WebRequest -Uri $pyUrl -OutFile $pyExe -UseBasicParsing
    $proc = Start-Process -FilePath $pyExe -ArgumentList "/quiet", "InstallAllUsers=0", "PrependPath=1", "Include_test=0" -Wait -PassThru
    Remove-Item -Path $pyExe -Force -ErrorAction SilentlyContinue
    if ($proc.ExitCode -ne 0) {
        throw "Python 3.11 installer exited with code $($proc.ExitCode)."
    }
    Refresh-SessionPath
    $found = Find-CompatiblePython $VenvPython
    if (-not $found) {
        throw "Python 3.11 was installed, but python.exe could not be located. Please restart your terminal and re-run install."
    }
    return $found
}

function Resolve-RequirementsFile([string]$GhostRoot, [string]$ScriptsDir) {
    $candidates = @(
        (Join-Path $ScriptsDir "requirements.txt"),
        (Join-Path $GhostRoot "docs\installation\requirements.txt"),
        (Join-Path $ScriptsDir "requirements-system1.txt")
    )
    foreach ($f in $candidates) {
        if (Test-Path $f) { return $f }
    }
    return $null
}

function Setup-PythonVenv([string]$GhostRoot, [string]$ScriptsDir) {
    Write-Step "Setting up Python 3.10-3.13 virtual environment & requirements"
    $venvDir = Join-Path $ScriptsDir ".venv"
    $venvPython = Join-Path $venvDir "Scripts\python.exe"

    $reqFile = Resolve-RequirementsFile $GhostRoot $ScriptsDir
    if (-not $reqFile) {
        Write-WarnMsg "No requirements.txt found; skipping Python package setup."
        return $null
    }
    Write-Info "Using requirements file: $reqFile"

    if (Test-CompatiblePython $venvPython) {
        $ver = (& $venvPython --version) 2>&1
        Write-Info "Existing virtualenv is compatible: $ver"
    } else {
        if (Test-Path $venvDir) {
            Remove-Item -Path $venvDir -Recurse -Force
        }
        $pyExe = Ensure-Python311 $venvPython
        $ver = (& $pyExe --version) 2>&1
        Write-Info "Creating virtualenv with $pyExe ($ver)..."
        & $pyExe -m venv $venvDir
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $venvPython)) {
            throw "Failed to create Python virtual environment at $venvDir."
        }
    }

    Write-Info "Installing Python packages into $venvDir ..."
    & $venvPython -m pip install --upgrade pip
    & $venvPython -m pip install -r $reqFile
    if ($LASTEXITCODE -ne 0) {
        throw "pip install failed."
    }

    & $venvPython -c "import gdown" *> $null
    if ($LASTEXITCODE -ne 0) {
        & $venvPython -m pip install "gdown>=5.2.0"
    }

    return $venvPython
}

function Flatten-DownloadedModels([string]$ModelsDir) {
    $nestedFiles = Get-ChildItem -Path $ModelsDir -Recurse -File | Where-Object {
        $_.DirectoryName -ne $ModelsDir -and ($_.Name -like "*.onnx" -or $_.Name -like "*.onnx.json")
    }
    foreach ($file in $nestedFiles) {
        $dest = Join-Path $ModelsDir $file.Name
        Move-Item -Path $file.FullName -Destination $dest -Force
    }
    Get-ChildItem -Path $ModelsDir -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
        if (-not (Get-ChildItem -Path $_.FullName -Force)) {
            Remove-Item -Path $_.FullName -Force
        }
    }
}

function Download-System1Models([string]$VenvPython, [string]$ModelsDir) {
    if ($SkipSystem1) {
        Write-Step "Skipping System-1 model download (-SkipSystem1)"
        return
    }

    Write-Step "Checking System-1 model (ghost_system1_int8.onnx)"
    $modelPath = Join-Path $ModelsDir "ghost_system1_int8.onnx"

    if ((Test-Path $modelPath) -and -not $Force) {
        $sizeBytes = (Get-Item $modelPath).Length
        if ($sizeBytes -gt 10000000) {
            $mb = [math]::Round($sizeBytes / 1MB, 1)
            Write-Info "System-1 model already present ($modelPath, $mb MB)."
            Precache-Tokenizer $VenvPython
            return
        }
    }

    if ($env:GHOST_SYSTEM1_MODEL_URL) {
        Write-Info "Downloading System-1 model from GHOST_SYSTEM1_MODEL_URL..."
        Invoke-WebRequest -Uri $env:GHOST_SYSTEM1_MODEL_URL -OutFile $modelPath -UseBasicParsing
    } else {
        if (-not $VenvPython -or -not (Test-Path $VenvPython)) {
            Write-WarnMsg "Python virtualenv unavailable; cannot run gdown for Google Drive download."
            return
        }
        Write-Info "Downloading System-1 & model files from Google Drive..."
        & $VenvPython -m gdown --folder $GDriveModelsUrl -O $ModelsDir --remaining-ok
        if ($LASTEXITCODE -ne 0) {
            Write-WarnMsg "Google Drive download failed. Please download manually from: $GDriveModelsUrl and place ghost_system1_int8.onnx in $ModelsDir"
            return
        }
        Flatten-DownloadedModels $ModelsDir
    }

    if (-not (Test-Path $modelPath)) {
        Write-WarnMsg "ghost_system1_int8.onnx was not found in $ModelsDir after download. Please check: $GDriveModelsUrl"
        return
    }

    Write-Info "System-1 model installed at: $modelPath"
    Precache-Tokenizer $VenvPython
}

function Precache-Tokenizer([string]$VenvPython) {
    if ($VenvPython -and (Test-Path $VenvPython)) {
        Write-Info "Pre-caching ModernBERT tokenizer (answerdotai/ModernBERT-base)..."
        try {
            & $VenvPython -c "from transformers import AutoTokenizer; AutoTokenizer.from_pretrained('answerdotai/ModernBERT-base')" *> $null
        } catch {
            Write-WarnMsg "Could not pre-cache ModernBERT tokenizer (it will download on first System-1 start)."
        }
    }
}

# --- Main Execution ---
$ctx = Resolve-GhostRoot
$Mode = $ctx.Mode
$GhostRoot = $ctx.Root
$ScriptsDir = Join-Path $GhostRoot "scripts"
$ModelsDir = Join-Path $ScriptsDir "models"

if (-not (Test-Path $ScriptsDir)) { New-Item -ItemType Directory -Force -Path $ScriptsDir | Out-Null }
if (-not (Test-Path $ModelsDir)) { New-Item -ItemType Directory -Force -Path $ModelsDir | Out-Null }

Write-Host "============================================================"
Write-Host "  Ghost Windows Installer (Mode: $Mode)"
Write-Host "  Target directory: $GhostRoot"
Write-Host "============================================================"

if (-not $SkipSystemDeps) {
    Install-VcRedist
    Ensure-Ffmpeg
}

Install-ObjectBox -GhostRoot $GhostRoot -Mode $Mode
$venvPy = Setup-PythonVenv -GhostRoot $GhostRoot -ScriptsDir $ScriptsDir
Download-System1Models -VenvPython $venvPy -ModelsDir $ModelsDir

Write-Host ""
Write-Host "============================================================" -ForegroundColor Green
Write-Host "  Ghost installation complete!" -ForegroundColor Green
Write-Host "  - Python venv : $venvPy"
Write-Host "  - System-1    : $(Join-Path $ModelsDir 'ghost_system1_int8.onnx')"
if ($Mode -eq "release") {
    Write-Host "  - Start Ghost : $(Join-Path $GhostRoot 'ghost.exe')"
} else {
    Write-Host "  - Start Ghost : flutter run"
}
Write-Host "============================================================" -ForegroundColor Green

if ($Start) {
    if ($Mode -eq "release") {
        $ghostExe = Join-Path $GhostRoot "ghost.exe"
        if (Test-Path $ghostExe) {
            Start-Process -FilePath $ghostExe -WorkingDirectory $GhostRoot
        }
    } else {
        Push-Location $GhostRoot
        try { flutter run } finally { Pop-Location }
    }
}
