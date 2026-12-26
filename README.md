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

Inicia FastAPI desde `backend/`:

```powershell
.\.venv\Scripts\python.exe -m app.serve
```

En otra terminal, desde la raíz:

```powershell
cd mobile
flutter pub get
flutter run
```

Para el emulador Android en modo debug, introduce `http://10.0.2.2:8000` en Ajustes junto con la clave del backend. La aplicación guarda la credencial en el almacenamiento seguro del dispositivo. Una compilación release requiere una URL HTTPS.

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
