# Auditoría de escrituras — BankSheetMobile

Fecha: 2026-12-27

## Resumen ejecutivo

El bloqueo observado no se genera en Flutter. Flutter recibe el código
`writes_disabled` del backend y muestra el mensaje correspondiente.

La causa exacta en el código versionado es:

1. `render.yaml` declara `WRITES_ENABLED` con valor `"false"`.
2. `backend/app/config.py` interpreta esa variable como el booleano
   `Settings.writes_enabled`, cuyo valor predeterminado también es `false`.
3. `backend/app/service.py` rechaza la mutación con `503 writes_disabled`
   cuando `repo.settings.writes_enabled` es falso.

El texto actual del código Flutter es:

> El servidor todavía no permite escrituras.

No existe en el código actual el literal exacto
"El servidor no permite escritura". Si ese texto aparece en una versión
instalada, corresponde a una versión anterior del APK o a otro texto
compilado. El flujo actual sí identifica `writes_disabled` y lo traduce a
la frase anterior.

## Alcance y restricciones

La auditoría se realizó con:

- pruebas sintéticas locales;
- SQLite en memoria o temporal;
- Google Sheets sintético en memoria;
- ninguna llamada real a Render;
- ninguna escritura real en Google Sheets;
- ninguna modificación ni eliminación de movimientos reales;
- ninguna limpieza de SQLite ni de la outbox;
- `WRITES_ENABLED` sin activar;
- `ALLOW_SCHEMA_MAINTENANCE` sin activar.

No se consultó el panel real de Render. Por tanto, no puede afirmarse que
la configuración desplegada sea idéntica a `render.yaml`.

## 1. Causa exacta del bloqueo

### Backend

La variable responsable es `WRITES_ENABLED`.

En `backend/app/config.py`, el campo:

```python
writes_enabled: bool = False
```

es leído por Pydantic Settings. La variable de entorno
`WRITES_ENABLED=false` se convierte en `False`, y
`WRITES_ENABLED=true` se convierte en `True`. Se verificó localmente:

```text
WRITES_ENABLED=false -> False
WRITES_ENABLED=true  -> True
```

En `backend/app/service.py`, `Ledger.apply()` aplica el bloqueo después
de comprobar revisión y estado:

```python
if not repo.settings.writes_enabled:
    raise Problem(503, "writes_disabled", ...)
```

Por ello, una modificación válida llega al backend, pero recibe
`503 writes_disabled` antes de construir o enviar la operación a Google
Sheets.

### Flutter

Flutter no tiene una bandera propia de escritura. En
`mobile/lib/core/sync.dart`, `LedgerApi.send()` envía `PATCH` para una
operación `update`, y el coordinador conserva el error remoto.

`syncMessage('writes_disabled')` convierte el código del backend en:

> El servidor todavía no permite escrituras.

El bloqueo ocurre en FastAPI. Flutter solo muestra el código devuelto.

### Configuración versionada

`render.yaml` contiene:

```yaml
- key: WRITES_ENABLED
  value: "false"
- key: ALLOW_SCHEMA_MAINTENANCE
  value: "false"
```

El valor real del panel de Render puede haber sido cambiado después de
crear el Blueprint. La única forma de confirmar el valor desplegado es
consultar `/api/v1/status` o `/api/v1/diagnostico` con la clave API.

## 2. Archivos y funciones involucradas

### Backend

- `backend/app/config.py`
  - `Settings.writes_enabled`.
- `backend/app/main.py`
  - `make_app()`.
  - `status()` expone `writes_enabled`.
  - `diagnostico()` expone `configuration.writes_enabled`.
  - `create()`, `edit()`, `delete()` y `restore()`.
- `backend/app/service.py`
  - `Ledger.apply()` aplica el bloqueo y la idempotencia.
  - `Ledger.requests()` construye las solicitudes de Google Sheets.
  - `Ledger.result()` devuelve la respuesta de mutación.
- `backend/app/sheets.py`
  - `Sheets.read()` carga el ledger.
  - `Sheets.parse_operations()` valida el registro persistente.
  - `Sheets.append_operation_request()` agrega el registro de operación.
- `backend/app/serve.py`
  - ejecuta un único worker (`workers=1`).
- `render.yaml`
  - declara `WRITES_ENABLED=false`.

### Flutter

- `mobile/lib/core/sync.dart`
  - `syncMessage()` traduce `writes_disabled`.
  - `LedgerApi.send()` construye POST/PATCH/DELETE.
  - `SyncCoordinator.run()` procesa la outbox y reintenta.
- `mobile/lib/core/store.dart`
  - `enqueue()`, `sending()`, `confirm()`, `fail()`, `resume()`.
  - conserva UUID, revisión, estado y operaciones pendientes.
- `mobile/lib/core/controller.dart`
  - `queue()` y `retry()`.
- `mobile/lib/features/movements.dart`
  - `_save()` crea la operación de actualización.
- `mobile/lib/core/movement.dart`
  - conserva `key`, `revision`, campos y estado.

## 3. Endpoints de creación, actualización y eliminación

### Creación

`POST /api/v1/movimientos`:

- usa `operation_id` como UUID de operación;
- usa `id` como UUID del movimiento;
- exige UUID distintos;
- escribe en una fila libre aprobada;
- copia la plantilla;
- agrega una fila al ledger `BSM_Operaciones`;
- repite el resultado si el mismo `operation_id` se reutiliza con el
  mismo contenido.

### Actualización

`PATCH /api/v1/movimientos/{identity}`:

- usa `operation_id` y `expected_revision`;
- modifica solo las celdas mapeadas que cambiaron;
- conserva `BSM_ID`, fórmulas y columnas externas;
- actualiza `BSM_UPDATED_AT` y `BSM_LAST_OP`;
- no crea una fila nueva;
- conserva el identificador del movimiento.

### Eliminación

`DELETE /api/v1/movimientos/{identity}`:

- exige `If-Match` y `Idempotency-Key`;
- usa el mismo ledger persistente;
- realiza desactivación lógica cuando está configurada;
- conserva identidad y revisión;
- repite el mismo resultado sin volver a escribir.

### Restauración

`POST /api/v1/papelera/{identity}/restaurar`:

- usa `operation_id` y `expected_revision`;
- restaura el estado activo;
- conserva la identidad y el contenido aprobado.

Los cuatro endpoints pasan por `Ledger.apply()`, por lo que el bloqueo
`WRITES_ENABLED` afecta a todas las mutaciones, no solo a la edición.

## 4. Auditoría de seguridad de escritura

### Persistencia del ledger `BSM_Operaciones`

El ledger se usa como evidencia persistente:

- cada operación se agrega al mismo lote que la mutación;
- se almacenan `operation_id`, entidad, acción, hash de solicitud,
  revisión esperada, revisión resultado, estado, resultado y fecha;
- una operación queda registrada en Google Sheets.

El ledger es obligatorio para escrituras. Si falta la pestaña,
`Ledger.apply()` responde `503 operations_unprepared`.

### Idempotencia

La idempotencia se basa en:

- `operation_id`;
- entidad;
- acción;
- hash de solicitud;
- revisión esperada;
- resultado persistido.

Reutilizar el mismo UUID con contenido distinto produce
`409 operation_mismatch`. Reutilizarlo para otro movimiento produce
`409 operation_reused`.

### Recuperación ante timeouts

Si Google Sheets aplica el lote, pero la respuesta se pierde:

- el backend responde `mutation_unconfirmed`;
- Flutter conserva la operación con estado incierto;
- el mismo UUID se vuelve a enviar;
- `X-BSM-Reconcile: true` permite comprobar evidencia antes de escribir;
- el ledger y `BSM_LAST_OP` permiten decidir si el envío ya fue aplicado.

La prueba sintética de timeout verificó que el mismo UUID conserva la
operación y evita un alta duplicada.

### Prevención de duplicados

Se protegen duplicados por:

- UUID de operación;
- UUID de movimiento;
- revisión;
- ledger persistente;
- `BSM_LAST_OP`;
- comprobación posterior al lote.

El parser rechaza operaciones duplicadas en el ledger.

### Operaciones pendientes antiguas

Una operación pendiente antigua puede conservarse en SQLite. La
sincronización:

- conserva el UUID;
- conserva el estado `sending`, `retry` o `attention`;
- no elimina la outbox al recibir un error ambigüo;
- permite reanudar una operación con `resume()`;
- usa el UUID original en el reintento.

La prueba `test_old_pending_operation_without_log_is_reexecuted`
verificó que una operación antigua sin evidencia del ledger se vuelve a
ejecutar, pero no se confunde con una repetición.

### Validación de estados

Se encontró un problema: el parser aceptaba una operación `DELETE`
registrada con `result_state="activo"`. Esto podía permitir que una
repetición devolviera un resultado incoherente con la acción.

Se corrigió en `backend/app/sheets.py`: una operación `DELETE` debe
registrar `papelera`; las demás acciones deben registrar `activo`.

La prueba anterior que aceptaba el estado incoherente fue cambiada por
`test_inconsistent_action_state_is_rejected`.

### Concurrencia

El servidor desplegado ejecuta un único worker (`workers=1`). El
`RLock` de `backend/app/sheets.py` serializa las solicitudes dentro de
ese proceso.

Existe una prueba que simula procesos independientes. Su resultado
esperado es incierto y falla cerrado, no una aplicación correcta
concurrente. Esa prueba no representa el despliegue actual de un único
worker.

No se recomienda cambiar a múltiples workers sin incorporar un bloqueo
interproceso o una estrategia de concurrencia externa.

### Consistencia entre SQLite y Google Sheets

El flujo local:

1. agrega la operación a `outbox`;
2. marca `sending`;
3. envía el mismo UUID;
4. confirma y actualiza el cache;
5. marca `synced`;
6. conserva operaciones ambiguas para revisión.

Si el servidor responde `mutation_unconfirmed`, Flutter no marca la
operación como sincronizada. Conserva el UUID y permite reconciliación.

## 5. Verificación de la edición de movimientos

Se verificó la edición de monto con el test sintético:

`test_edit_only_changes_mapped_cells_and_preserves_formulas`.

El test ahora confirma:

- el monto cambia en la celda mapeada;
- el número de filas no cambia;
- el `BSM_ID` permanece igual;
- las demás celdas mapeadas no cambian;
- las fórmulas y datos externos se conservan.

La implementación `Ledger.requests()` usa `action == "UPDATE"` y escribe
solo las celdas cuyo valor cambió. La actualización se aplica a
`row.number`, es decir, a la fila encontrada por identidad, no a una fila
nueva.

El reintento conserva el mismo `operation_id`. El backend devuelve
`replay=true` si el ledger confirma la operación anterior.

## 6. Problemas encontrados

1. **Bloqueo operativo esperado:** `WRITES_ENABLED=false` en el Blueprint.
2. **Texto exacto diferente:** el código actual no contiene el literal
   exacto citado por el usuario.
3. **Validación incoherente del ledger:** se aceptaba una operación
   `DELETE` con estado `activo`. Corregido.
4. **Evidencia de producción insuficiente:** no se verificó el panel real
   de Render, el permiso Editor de la cuenta de servicio ni la pestaña
   `BSM_Operaciones` en el libro real.

No se encontraron fallos en la ruta de actualización de monto,
la conservación del UUID ni la recuperación de timeout.

## 7. Correcciones implementadas

### Backend

Se añadió en `backend/app/sheets.py` la validación de estado por acción:

- `DELETE` exige `papelera`;
- `CREATE`, `UPDATE` y `RESTORE` exigen `activo`.

### Pruebas

Se modificaron:

- `backend/tests/test_operations.py`
  - `test_inconsistent_action_state_is_rejected`.
- `backend/tests/test_ledger.py`
  - el test de edición ahora verifica cantidad de filas y `BSM_ID`.

No se modificó la arquitectura, el valor de `WRITES_ENABLED` ni
`ALLOW_SCHEMA_MAINTENANCE`.

## 8. Pruebas ejecutadas y resultados

### Backend

Comando:

```text
py -3.12 -m pytest -q
```

Resultado:

```text
65 passed
```

Incluyó pruebas de:

- actualización de monto;
- conservación de fórmulas;
- identidad y ausencia de fila nueva;
- replay de operaciones;
- timeout después de aplicar;
- operaciones antiguas sin log;
- concurrencia dentro del proceso;
- validación del ledger;
- diagnóstico.

### Flutter

Comando:

```text
flutter test
```

Resultado:

```text
All tests passed
```

Incluyó pruebas de:

- conservación del UUID tras timeout;
- reintento;
- estados de outbox;
- mensajes de error;
- cambio de libro;
- clasificación de errores HTTP.

### Interpretación de configuración

Se ejecutó `Settings(_env_file=None)` con `WRITES_ENABLED=false` y
`WRITES_ENABLED=true`; los valores resultantes fueron `False` y `True`.

No se ejecutaron escrituras reales.

## 9. Variables necesarias en Render

### Variables obligatorias

| Variable | Valor esperado |
|---|---|
| `APP_ENV` | `production` |
| `APP_API_KEY` | clave secreta de al menos 32 caracteres |
| `GOOGLE_CREDS_JSON` | JSON completo de la cuenta de servicio |
| `SPREADSHEET_ID` | ID del libro Google Sheets |
| `SHEET_MAPPING_PATH` | `/etc/secrets/mapping.local.json` |
| `WRITES_ENABLED` | `false` hasta autorización; `true` solo al habilitar |
| `ALLOW_SCHEMA_MAINTENANCE` | `false` |
| `GOOGLE_TIMEOUT_SECONDS` | `20` |

### Variables opcionales

| Variable | Valor predeterminado |
|---|---|
| `OPERATIONS_SHEET_NAME` | `BSM_Operaciones` |
| `SHEET_NAME` | `Movimientos` |
| `CATALOG_SHEET_NAME` | `Catalogos` |
| `TRASH_SHEET_NAME` | `BSM_Papelera` |

`GOOGLE_CREDS_PATH` no es necesaria si `GOOGLE_CREDS_JSON` está
configurada. Si ambas existen, el JSON tiene prioridad.

El Secret File `mapping.local.json` debe montarse en:

```text
/etc/secrets/mapping.local.json
```

## 10. Procedimiento seguro para habilitar escrituras

No ejecutar este procedimiento durante una prueba destructiva.

1. Crear un backup del libro real y confirmar su versión.
2. Preparar una copia o entorno aislado para la prueba.
3. Confirmar en Render que `WRITES_ENABLED=false`.
4. Confirmar que `ALLOW_SCHEMA_MAINTENANCE=false`.
5. Consultar `/api/v1/status` y `/api/v1/diagnostico` con la clave API.
6. Verificar en el diagnóstico:
   - `ok=true`;
   - `structure_ready=true`;
   - `configuration.writes_enabled=false`;
   - `configuration.maintenance_enabled=false`;
   - `google.sheets.operaciones=true`.
7. Cambiar únicamente `WRITES_ENABLED` a `true`.
8. Redeploy/reinicio de Render.
9. Esperar a que `/health` responda 200.
10. Consultar nuevamente `/api/v1/status` y `/api/v1/diagnostico`.
11. Confirmar `writes_enabled=true` y
    `maintenance_enabled=false`.
12. En la copia aislada, crear un movimiento de prueba.
13. Modificar únicamente el monto de ese movimiento de prueba.
14. Reintentar la misma operación una vez.
15. Verificar en Google Sheets:
    - no aparece una fila nueva;
    - el `BSM_ID` no cambia;
    - el monto cambia en la fila correcta;
    - `BSM_LAST_OP` contiene el UUID de operación;
    - `BSM_Operaciones` contiene una única fila para esa operación;
    - la revisión cambia una sola vez.
16. Si aparece cualquier anomalía, volver `WRITES_ENABLED=false`,
    detener la sincronización de dispositivos y revisar la cola antes de
    continuar.

No ejecutar la prueba de escritura en el libro real. Si no existe una
copia aislada autorizada, la habilitación puede hacerse solo para
preparación, pero no se debe ejecutar el smoke test de escritura.

## 11. Estado final

### ¿Está el backend listo para permitir escrituras en producción?

**No se declara listo para producción todavía.**

El backend está preparado en código y las pruebas locales pasan, pero:

- el Blueprint versionado mantiene `WRITES_ENABLED=false`;
- el panel real de Render no fue consultado;
- el permiso Editor de la cuenta de servicio no fue confirmado en vivo;
- la pestaña `BSM_Operaciones` del libro real no fue comprobada en vivo;
- no se ejecutó una escritura real durante esta auditoría.

El bloqueo actual está explicado y el código no presenta el problema
de validación de estado encontrado. La habilitación debe hacerse de
forma controlada, con `ALLOW_SCHEMA_MAINTENANCE=false`, después de
confirmar el estado real de Render y del libro.
