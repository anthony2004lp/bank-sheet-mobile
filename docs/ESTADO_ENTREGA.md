# BankSheetMobile · Entrega de construcción C0–C7

El código y la configuración de construcción están en el repositorio local existente. La validación funcional y la configuración contra una copia de Google Sheets quedan pendientes de autorización. El libro personal conserva su estado.

## Entregables

| Fase | Alcance entregado | Ubicación |
|---|---|---|
| C0 | Inspección de la rama `main`, documentos, estado Git y SDK. El checkout contenía README y las dos especificaciones. No se encontró un Excel de referencia ni el archivo de contexto original. | `README.md`, `docs/` y prompt maestro preservado |
| C1 | Configuración, autenticación, errores, límites, registros sin cuerpos ni credenciales, reglas de dominio y API v1 documentada | `backend/app/main.py`, `security.py`, `config.py`, `domain.py`, `api_models.py` |
| C2 | Adaptador Google, catálogo, snapshots, revisiones, idempotencia, CRUD, papelera y estadísticas. Inspección, borrador de mapeo, propuesta, migración y sello de estructura | `backend/app/sheets.py`, `service.py`, `backend/scripts/sheets_admin.py`, `backend/mapping.example.json` |
| C3 | Flutter Material 3 en español, Riverpod, Dio, almacenamiento de clave con Android Keystore, SQLite con migraciones Drift y preferencias | `mobile/lib/app.dart`, `core/` y `mobile/android/` |
| C4 | Cola durable, proyección, revisión base, reintentos, recuperación de envíos ambiguos, coordinación en SQLite y resolución de conflictos | `mobile/lib/core/store.dart`, `sync.dart` y `mobile/lib/main.dart` |
| C5 | Inicio, consulta, alta, detalle, edición, eliminación confirmada, restauración, filtros, estadísticas, sincronización y ajustes | `mobile/lib/features/` |
| C6 | Dependencias fijadas, Docker, Blueprint, variables de ejemplo, bloqueo de HTTP en release y configuración de firma privada | `backend/Dockerfile`, `backend/requirements*.txt`, `mobile/pubspec.lock`, `render.yaml`, `docs/MANUAL_CONFIGURACION.md` |
| C7 | Pruebas preparadas de dominio, API, Sheets sintético, SQLite, sincronización y flujo Android. Casos de aceptación P01–P17 con datos de ejemplo | `backend/tests/`, `mobile/test/`, `mobile/integration_test/` y `docs/PLAN_PRUEBAS.md` |

## Decisiones y límites

- Se adoptó una región acotada de filas previamente formateadas. La papelera archiva el contenido de la fila mediante un lote y conserva la posición original para restaurar sin desplazar referencias. La región, las plantillas y la compatibilidad de la estrategia se revisan en el libro antes de activarla. Una posición ocupada, una huella distinta o un UUID duplicado detienen la operación.
- La caché SQLite usa Drift con SQL versionado. Guarda importes en céntimos y separa la foto confirmada de la proyección. El esquema conserva una marca para reconciliar envíos ambiguos incluso si falla otra solicitud antes de comprobar su resultado.
- La app permite registrar offline después de disponer de datos y catálogo iniciales. El primer acceso requiere conectar al backend. WorkManager ejecuta sincronización cuando Android y la red lo permiten. Render gratuito puede requerir tiempo para reactivarse.
- La escritura se prepara para un solo trabajador. Google Sheets puede recibir cambios humanos simultáneos. El código comprueba la revisión y el resultado, y exige intervención cuando falta evidencia suficiente. Evita ordenar o editar el libro durante envíos.
- El balance suma únicamente movimientos activos confirmados. Los saldos iniciales, ajustes del libro y referencias se comprueban durante la conciliación de la copia.

## Acciones ejecutadas

| Acción de construcción | Resultado |
|---|---|
| `flutter create --no-pub --platforms=android --org com.banksheetmobile --project-name banksheetmobile .android-scaffold` | Estructura Android generada con Flutter 3.38.5. Se incorporó a `mobile/` |
| `flutter pub get` desde `mobile/` | Dependencias resueltas y `pubspec.lock` generado |
| `uv pip compile --python-version 3.12 --generate-hashes backend/requirements.in -o backend/requirements.txt` | Dependencias de servicio resueltas con versiones y hashes |
| `uv pip compile --python-version 3.12 --generate-hashes -c backend/requirements.txt backend/requirements-dev.in -o backend/requirements-dev.txt` | Dependencias de validación fijadas con hashes |
| `dart format lib test integration_test` y formateo focalizado | Fuentes Dart formateadas |
| `dart analyze` desde `mobile/` | Sin incidencias en el código ni en los archivos de validación |
| `ast.parse` con gramática Python 3.12, lectura sintáctica JSON/XML y `git diff --check` | 13 archivos Python analizados, JSON y XML sin errores de sintaxis y diff sin errores. Git indicó la conversión de finales de línea de README en Windows |

Las primeras invocaciones de Flutter y la resolución de PyPI encontraron restricciones locales del SDK y la red. La generación y la resolución se completaron mediante la vía autorizada del entorno. El APK y la imagen Docker se dejaron para la validación de construcción. No se ejecutaron suites unitarias, funcionales, integración, pruebas de humo ni recorridos manuales. Tampoco se inició FastAPI, se consultó un libro de Google Sheets, se desplegó Render ni se hicieron commits o push.

## Para pasar a validación

1. Autoriza las pruebas sintéticas locales. Este paso incluye comprobar la construcción de Android y del contenedor en el entorno de validación.
2. Indica una copia aislada para inspección y conciliación. Proporciona su ID y acceso de cuenta de servicio por un canal privado. Confirma el mapeo, la zona horaria, el tratamiento de ajustes y las fórmulas de saldo antes de ensayar la migración y la papelera.
3. Valida en Android y, si autorizas el despliegue de validación, en Render apuntando a la copia. Conserva los registros de pruebas y conciliación.
4. La activación del libro personal, su migración, el push y el despliegue en producción requieren autorización separada.

Consulta el [manual de configuración](MANUAL_CONFIGURACION.md) y el [plan de validación](PLAN_PRUEBAS.md).
