# Inicia el backend FastAPI y la app Flutter al mismo tiempo.
# Uso: .\dev.ps1 [-Device <id-o-nombre>]
[CmdletBinding()]
param(
    [string]$Device
)

$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$backendDir = Join-Path $root 'backend'
$mobileDir = Join-Path $root 'mobile'
$python = Join-Path $backendDir '.venv\Scripts\python.exe'
$envFile = Join-Path $backendDir '.env'
$runtimeDir = Join-Path $backendDir '.runtime'
$stdoutLog = Join-Path $runtimeDir 'dev-backend.out.log'
$stderrLog = Join-Path $runtimeDir 'dev-backend.err.log'

function Stop-Backend {
    param($Process)
    if ($Process -and -not $Process.HasExited) {
        Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
        try { $Process.WaitForExit(5000) | Out-Null } catch { }
        Write-Host 'Backend detenido.' -ForegroundColor Yellow
    }
}

if (-not (Test-Path -LiteralPath $python)) {
    Write-Host 'No se encontró backend\.venv\Scripts\python.exe. Crea el entorno e instala requirements.txt (consulta el README).' -ForegroundColor Red
    exit 1
}

if (-not (Test-Path -LiteralPath $envFile)) {
    Write-Host 'No se encontró backend\.env. Copia backend\.env.example a backend\.env y complétalo.' -ForegroundColor Red
    exit 1
}

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Host 'No se encontró el comando flutter en PATH.' -ForegroundColor Red
    exit 1
}

& $python -c 'import fastapi, uvicorn' 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host 'El entorno backend\.venv no tiene las dependencias instaladas. Ejecuta pip install --require-hashes -r requirements.txt dentro de backend (consulta el README).' -ForegroundColor Red
    exit 1
}

$port = 8000
$portLine = Select-String -LiteralPath $envFile -Pattern '^\s*PORT\s*=\s*(\d+)\s*$' | Select-Object -First 1
if ($portLine) {
    $port = [int]$portLine.Matches[0].Groups[1].Value
}
$healthUrl = "http://127.0.0.1:$port/health"

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $port)
try {
    $listener.Start()
} catch {
    Write-Host "El puerto $port ya está en uso. Detén el proceso que lo ocupa o cambia PORT en backend\.env." -ForegroundColor Red
    exit 1
} finally {
    $listener.Stop()
}

New-Item -ItemType Directory -Force -Path $runtimeDir | Out-Null

if (-not (Test-Path -LiteralPath (Join-Path $mobileDir '.dart_tool\package_config.json'))) {
    Write-Host 'Instalando dependencias de Flutter (flutter pub get)...' -ForegroundColor Cyan
    Push-Location $mobileDir
    try {
        & flutter pub get
        if ($LASTEXITCODE -ne 0) {
            throw 'flutter pub get falló. Revisa la salida anterior.'
        }
    } finally {
        Pop-Location
    }
}

$backend = $null
$exitCode = 1

try {
    Write-Host "Iniciando backend en el puerto $port..." -ForegroundColor Cyan
    Write-Host "Registros del backend: $stdoutLog y $stderrLog" -ForegroundColor DarkGray
    $backend = Start-Process -FilePath $python -ArgumentList '-m', 'app.serve' `
        -WorkingDirectory $backendDir -WindowStyle Hidden `
        -RedirectStandardOutput $stdoutLog -RedirectStandardError $stderrLog -PassThru

    $ready = $false
    for ($attempt = 0; $attempt -lt 60; $attempt++) {
        if ($backend.HasExited) {
            break
        }
        try {
            $response = Invoke-WebRequest -Uri $healthUrl -UseBasicParsing -TimeoutSec 2
            if ($response.StatusCode -eq 200) {
                $ready = $true
                break
            }
        } catch { }
        Start-Sleep -Milliseconds 500
    }

    if (-not $ready) {
        $details = ''
        if (Test-Path -LiteralPath $stderrLog) {
            $details = (Get-Content -LiteralPath $stderrLog -Tail 15 -ErrorAction SilentlyContinue) -join [Environment]::NewLine
        }
        throw "El backend no respondió en $healthUrl. Revisa $stderrLog. $details"
    }

    Write-Host 'Backend listo. Iniciando Flutter...' -ForegroundColor Green
    Write-Host "En el emulador Android, configura http://10.0.2.2:$port y tu clave en Ajustes." -ForegroundColor DarkGray

    $runArgs = @('run')
    if ($Device) {
        $runArgs += @('-d', $Device)
    }

    Push-Location $mobileDir
    try {
        & flutter @runArgs
        $exitCode = $LASTEXITCODE
    } finally {
        Pop-Location
    }
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    $exitCode = 1
} finally {
    Stop-Backend -Process $backend
}

exit $exitCode
