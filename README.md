# BankSheetMobile

Registro contable personal para Android. Después de la primera sincronización, la app permite consultar el historial y guardar movimientos sin conexión. FastAPI sincroniza los cambios con Google Sheets. La app muestra por separado el saldo confirmado y la proyección con operaciones pendientes.

En un libro preparado para desactivación en fila, un movimiento inactivo conserva su importe y su posición en Sheets. Queda excluido del saldo y del conteo de activos. El detalle muestra las fechas registradas de alta, última edición y desactivación, y ofrece restaurar el movimiento.

## Inicio local

Requisitos de construcción: Python 3.12, Flutter 3.38.5 con Dart 3.10.4, JDK 17, Android SDK y NDK 28.2.13676358.

Desde la raíz del repositorio, en PowerShell:

```powershell
cd backend
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install --require-hashes -r requirements.txt
Copy-Item .env.example .env
```

Completa el `.env` local con la credencial de la API, el acceso a Sheets y el mapeo del libro. Prepara y concilia primero una copia aislada. El ejemplo deja deshabilitadas las escrituras y el mantenimiento. Consulta el manual antes de habilitarlos.

### Backend y app al mismo tiempo

Con el entorno preparado y un emulador o dispositivo Android disponible, ejecuta desde la raíz:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\dev.ps1
```

Si tu política de ejecución ya permite scripts locales, basta con `.\dev.ps1`. Para elegir un dispositivo concreto, pasa `-Device` con el identificador que muestra `flutter devices`:

```powershell
.\dev.ps1 -Device emulator-5554
```

El script `dev.ps1` funciona así:

1. Comprueba que existan `backend\.venv\Scripts\python.exe`, `backend\.env`, las dependencias de Python instaladas y el comando `flutter`. Lee `PORT` de `backend\.env` (8000 por defecto) y verifica que el puerto esté libre.
2. Si `mobile\.dart_tool\package_config.json` no existe, ejecuta `flutter pub get`.
3. Inicia FastAPI (`python -m app.serve`) en segundo plano desde `backend` y guarda su salida en `backend\.runtime\dev-backend.out.log` y `backend\.runtime\dev-backend.err.log`.
4. Espera hasta 30 segundos a que `http://127.0.0.1:<PORT>/health` responda.
5. Ejecuta `flutter run` en primer plano desde `mobile`, de modo que la terminal sigue siendo interactiva para hot reload (`r`) y salida (`q`).
6. Al cerrar Flutter con `q` o pulsar `Ctrl+C`, detiene el backend. Si la app no arranca o el backend falla, muestra el error y también limpia el proceso.

Los registros del backend se sobrescriben en cada ejecución. En el emulador Android, introduce `http://10.0.2.2:8000` en Ajustes junto con la clave del backend. La aplicación guarda la credencial en el almacenamiento seguro del dispositivo. Una compilación release requiere una URL HTTPS.

### Cómo se crea `dev.ps1`

`dev.ps1` se versiona en la raíz del repositorio, así que al clonar el proyecto ya está incluido y no hace falta crearlo. Si necesitas recrearlo desde cero:

1. Crea el archivo en la raíz:
   ```powershell
   New-Item -ItemType File -Path .\dev.ps1 -Force
   ```
2. Abre `dev.ps1` con un editor y pega el [código completo](#código-completo-de-devps1) que aparece más abajo.
3. Guarda el archivo como **UTF-8 con BOM** (`UTF-8 with BOM` en VS Code o `UTF-8` en el Bloc de notas). Windows PowerShell 5.1 necesita esa marca para mostrar correctamente los acentos.
4. Comprueba que la sintaxis sea válida:
   ```powershell
   $errors = $null
   [System.Management.Automation.Language.Parser]::ParseFile("$PWD\dev.ps1", [ref]$null, [ref]$errors) | Out-Null
   if ($errors.Count -eq 0) { 'Sintaxis correcta' } else { $errors }
   ```
5. Ejecuta el script con `powershell -NoProfile -ExecutionPolicy Bypass -File .\dev.ps1`.

El script se construye con estas piezas:

- `param([string]$Device)` permite pasar el dispositivo a `flutter run -d`.
- `$PSScriptRoot` fija la raíz del repositorio aunque el script se invoque desde otra carpeta; desde ahí se resuelven `backend`, `mobile` y los logs.
- Las validaciones iniciales comprueban `.venv`, `.env`, `flutter` y las dependencias de Python antes de arrancar nada.
- Se lee `PORT` de `backend\.env`, se comprueba que el puerto esté libre y se define la URL de `/health`.
- `Start-Process` lanza `python -m app.serve` en segundo plano con la salida redirigida a `backend\.runtime\dev-backend.*.log`.
- Un bucle consulta `/health` hasta que el backend responde o falla.
- `Push-Location` entra en `mobile` y ejecuta `flutter run` en primer plano; `try/finally` devuelve la ubicación y detiene el backend con `Stop-Process`.

<details id="código-completo-de-devps1">
<summary><strong>Código completo de <code>dev.ps1</code></strong></summary>

```powershell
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
```

</details>

### Ejecución manual en dos terminales

Si prefieres lanzar cada proceso por separado, inicia FastAPI desde `backend`:

```powershell
.\.venv\Scripts\python.exe -m app.serve
```

Y en otra terminal, desde `mobile`:

```powershell
flutter pub get
flutter run
```

## Validación

El flujo de alta, lectura, edición y desactivación se comprobó desde el emulador contra una copia aislada de Google Sheets. Tras desactivar el movimiento de prueba, la fila conservó sus fechas y su importe, y el saldo y el conteo volvieron a sus valores iniciales. Pasaron 17 pruebas del backend y 6 de Flutter. El detalle de esa sesión y sus capturas se conservan localmente en `docs/VALIDACION_COPIA.md` y `evidencia-banksheet/`.

## Archivos para Git

Versiona el código, los datos sintéticos de prueba, `backend/.env.example`, `backend/mapping.example.json`, `mobile/android/key.properties.example`, `mobile/pubspec.lock`, los requisitos fijados de Python y el Gradle Wrapper. Guarda las configuraciones reales, las credenciales de Google, los mapas sellados, los respaldos, los archivos financieros y las evidencias de la copia en rutas locales ignoradas. Los APK y otros binarios de compilación se generan por separado.

## Documentación

- [Configuración local, Render y firma del APK](docs/MANUAL_CONFIGURACION.md)
- [Inspección, mapeo y migración de una copia](docs/MAPEO_GOOGLE_SHEETS.md)
- [Arquitectura](docs/ARQUITECTURA.md)
- [Contrato REST](docs/CONTRATO_API.md)
- [Sincronización, conflictos y recuperación](docs/SINCRONIZACION.md)
- [Plan de pruebas](docs/PLAN_PRUEBAS.md)
- [Informe de construcción C0–C7](docs/ESTADO_ENTREGA.md)
