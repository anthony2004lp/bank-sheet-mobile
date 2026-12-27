# Arquitectura

```mermaid
flowchart LR
    UI[Material 3] --> RV[Riverpod y controlador]
    RV --> DB[Drift y SQLite]
    RV --> SY[Coordinador de sincronización]
    WM[WorkManager] --> SY
    SY --> DB
    SY --> SS[Android Keystore]
    SY -->|HTTPS| API[FastAPI]
    API --> LD[Reglas de movimientos]
    LD --> GS[Google Sheets]
```

| Responsabilidad | Implementación |
|---|---|
| API, errores y entrada | `backend/app/main.py`, `security.py` y `config.py` |
| Dinero, filtros y casos de uso | `backend/app/domain.py` y `service.py` |
| Lectura tipada, huella estructural y mutaciones | `backend/app/sheets.py` |
| Inspección y migración autorizada | `backend/scripts/sheets_admin.py` |
| Interfaz y control de estado | `mobile/lib/app.dart`, `features/` y `core/controller.dart` |
| Caché, migraciones y cola | `mobile/lib/core/store.dart` |
| Transporte, credencial y coordinación | `mobile/lib/core/sync.dart` y `mobile/lib/main.dart` |

La app usa Drift con esquema SQL versionado y consultas tipadas en la capa de almacenamiento. SQLite conserva céntimos, estados, cola y conflictos. Dart calcula métricas sobre céntimos enteros. Python usa Decimal para dinero y convierte al tipo acordado de Sheets únicamente en la escritura de celdas. El proceso del backend usa un trabajador y serializa los lotes de mutación. Render no necesita disco persistente.

La tabla contable usa una región de filas reservada acordada por libro. Un alta ocupa una fila disponible de esa región. La copia validada usa desactivación en fila: conserva el movimiento y lo excluye de los totales mediante un estado explícito y fórmulas revisadas. El repositorio mantiene también el modo de papelera técnica para mapeos que archivaban filas en otra hoja y restauraban en la posición original. El procedimiento de activación exige revisar las fórmulas y conciliar el libro para la estrategia elegida.

La idempotencia persistente se apoya en una pestaña técnica del mismo libro, seleccionada por `BSM_MODE`: `BSM_Operaciones` en producción o `BSM_Operaciones_Pruebas` en test. Cada mutación y su fila de operación se confirman en el mismo `batchUpdate`, de modo que un reintento recupera el resultado desde Sheets incluso tras reiniciar o desplegar el backend. El alcance del libro incluye modo, hoja de movimientos y registro. La pestaña se prepara y sella solo en la copia autorizada; el libro real no se modifica desde el repositorio.
