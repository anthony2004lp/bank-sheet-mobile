# Auditoría de aislamiento BSM

## Conclusión

La implementación separa explícitamente los destinos de prueba y producción mediante `BSM_MODE`.

- `BSM_MODE=test` selecciona `BSM_Pruebas` y `BSM_Operaciones_Pruebas`.
- `BSM_MODE=production` selecciona exactamente `Movimientos` y `BSM_Operaciones`.
- El modo test rechaza nombres de producción.
- El modo production rechaza nombres de prueba.
- El alcance del libro incluye modo, hoja de movimientos y registro de operaciones.

## Auditoría inicial

Se inspeccionaron backend FastAPI, configuración, Google Sheets repository, mapeo, validación, ledger, idempotencia, revisiones, concurrencia, `book_scope`, SQLite, migraciones, Flutter, outbox y operaciones pendientes.

### Puntos que seleccionaban hojas

1. `backend/app/config.py`: nombres de hojas y modo.
2. `backend/app/sheets.py`: lectura de movimientos, catálogo, papelera y registro.
3. `backend/app/main.py`: alcance de libro y estado del servidor.
4. `backend/scripts/sheets_admin.py`: inspección y mantenimiento de la hoja configurada.
5. `backend/scripts/prepare_operations_log.py`: preparación del registro.
6. `backend/scripts/prepare_logical_copy.py`: procedimiento restringido a `Movimientos`.
7. `mobile/lib/core/sync.dart`: recibe el alcance del servidor y protege la cola.
8. `mobile/lib/core/store.dart`: guarda el alcance por operación y migra el outbox.

El alcance anterior era `digest(spreadsheet_id, sheet_name)`. No distinguía el registro de operaciones ni el entorno. Ese punto fue corregido.

## Configuración implementada

`Settings` usa `BSM_MODE` con valores `test` y `production`.

- Los nombres de hojas quedan vacíos en la configuración y se derivan tras validar el modo.
- En test, nombres explícitos distintos de `BSM_Pruebas` o `BSM_Operaciones_Pruebas` producen error de configuración.
- En production, nombres distintos de `Movimientos` o `BSM_Operaciones` producen error.
- `Settings.book_scope` usa:
  `spreadsheet_id + bsm_mode + sheet_name + operations_sheet_name`.

El estado `/api/v1/status` devuelve `bsm_mode` y el alcance nuevo.

## Separación del registro de operaciones

El repository usa `operations_sheet_name` en todas las lecturas y escrituras. El registro de prueba es independiente del registro de producción.

Las pruebas verifican que una operación aplicada al repositorio test:

- queda en `BSM_Operaciones_Pruebas`;
- no modifica `BSM_Operaciones`;
- no aparece en el registro de producción.

## Idempotencia, revisiones y concurrencia

El ledger conserva el comportamiento existente:

- mismo UUID + mismo payload: replay;
- mismo UUID + payload distinto: `operation_mismatch`;
- UUID reutilizado para otro movimiento: `operation_reused`;
- revisión esperada incorrecta: `revision_conflict`;
- estado incorrecto: `state_conflict`;
- operaciones concurrentes siguen serializadas por el bloqueo existente.

El registro persistente se mantiene en la pestaña seleccionada por el modo.

## `book_scope` y operaciones pendientes

Flutter conserva `book_scope` en cada fila del outbox. La migración SQLite v4 agrega la columna y completa operaciones antiguas con el alcance actual.

El coordinador de sincronización:

1. consulta `/status`;
2. compara el alcance del servidor;
3. rechaza cambio de libro;
4. marca una operación pendiente como `attention/different_book`;
5. no envía esa operación al servidor nuevo.

No se borró SQLite, no se reinició la base y no se modificaron operaciones pendientes.

## Preparación segura

Se añadió `backend/scripts/prepare_test_sheets.py`.

- requiere `BSM_MODE=test`;
- requiere el ID explícito del libro;
- requiere mantenimiento local y escrituras normales deshabilitadas;
- aborta si existe cualquiera de las pestañas de prueba;
- obtiene encabezados y fórmulas del mapeo real;
- crea solo las pestañas de prueba;
- verifica encabezados, fórmulas e IDs;
- genera un mapeo nuevo para la hoja de prueba.

La preparación real creó:

- `BSM_Pruebas` con ID de hoja `1000`;
- `BSM_Operaciones_Pruebas` con ID de hoja `1001`.

## Protección de producción

No se modificó Render, `SPREADSHEET_ID`, `APP_API_KEY`, `WRITES_ENABLED` de Render ni `ALLOW_SCHEMA_MAINTENANCE` de Render.

La preparación y la integración real escribieron únicamente en las pestañas de prueba. `Movimientos` conservó el ID `1297160501` y `BSM_Operaciones` no fue creada ni modificada.

## Riesgos residuales

- `backend/mapping.test.json` queda asociado al ID de hoja `1000`; recrear la pestaña exige regenerar el mapeo.
- La limpieza real dejó el movimiento sintético en la papelera de prueba. Es un registro sintético y no afecta producción.
- El registro de prueba conserva operaciones sintéticas; no existe una limpieza general, por diseño.
- El modo test debe usar `SHEET_MAPPING_PATH=mapping.test.json` para apuntar al ID de la hoja de prueba.
