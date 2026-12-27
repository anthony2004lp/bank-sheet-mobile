# Corrección A-01: idempotencia persistente

## 1. Causa original

El backend guardaba la última operación solo en `BSM_LAST_OP` de la fila. Después de `DELETE op1 -> RESTORE op2`, el reenvío tardío de `DELETE op1` ya no era la última operación de la fila y podía volver a ejecutar el movimiento. La evidencia de `op1` no sobrevivía a reinicios ni despliegues.

## 2. Solución arquitectónica

El backend usa `BSM_Operaciones` como fuente de verdad persistente. Antes de escribir, lee el registro completo y busca `operation_id`. Si coincide, valida entidad, acción, hash de contenido y revisión esperada; si todo coincide devuelve el resultado original con `replay=true`. Si no coincide responde `409`.

La operación se registra en el mismo `batchUpdate` que modifica el movimiento. Después del lote, el backend vuelve a leer el movimiento y el registro para confirmar ambos.

## 3. Estructura del registro

La pestaña contiene nueve columnas, en este orden:

`BSM_OPERATION_ID | BSM_ENTITY_ID | BSM_ACTION | BSM_REQUEST_HASH | BSM_EXPECTED_REVISION | BSM_RESULT_REVISION | BSM_RESULT_STATE | BSM_RESULT_JSON | BSM_RECORDED_AT`

Las acciones válidas son `CREATE`, `UPDATE`, `DELETE` y `RESTORE`. El hash es SHA-256 de acción, entidad, revisión esperada y cambios solicitados. `BSM_RESULT_JSON` conserva el movimiento resultante completo.

## 4. Estrategia de atomicidad

El lote contiene las solicitudes del movimiento y una solicitud `appendCells` para el registro. `batchUpdate` proporciona atomicidad intra-request, por lo que el movimiento y el registro se aplican juntos en el mecanismo de Google Sheets. El backend confirma el movimiento y el registro después.

No se afirma exclusión mutua global: `RLock` solo serializa solicitudes dentro de una instancia/proceso. Dos instancias simultáneas de Render pueden leer el mismo estado antes de escribir. A-02 sigue pendiente.

## 5. UUID repetidos

Un `operation_id` con la misma entidad, acción, contenido y revisión esperada devuelve el resultado persistido con `replay=true`. No se genera un nuevo lote.

## 6. UUID reutilizado con contenido distinto

Otro movimiento responde `409 operation_reused`. Otra acción, revisión esperada o contenido responde `409 operation_mismatch`. El backend no escribe.

## 7. Integración Flutter/outbox

No fue necesario modificar Flutter. La app conserva el UUID existente de la cola SQLite, los reintentos/backoff y la reconciliación. La respuesta `replay=true` es compatible con el contrato actual. Los códigos `operation_reused` y `operation_mismatch` siguen siendo conflictos de revisión para el coordinador.

## 8. Archivos modificados

- `backend/app/config.py`: nombre configurable de `BSM_Operaciones`.
- `backend/.env.example`: variable `OPERATIONS_SHEET_NAME`.
- `backend/app/sheets.py`: estructura, lectura/validación, huella, registro y solicitud de append.
- `backend/app/service.py`: detección previa, replay, conflictos, batch combinado y reconciliación.
- `backend/tests/conftest.py`: proveedor sintético con pestaña de operaciones y lotes.
- `backend/tests/test_operations.py`: escenarios A-01 y validación de contenido persistido.
- `backend/scripts/prepare_operations_log.py`: dry-run, preparación y verificación de ID/encabezados.
- `backend/scripts/sheets_admin.py`: revisión y sellado con la pestaña preparada.
- `docs/ARQUITECTURA.md`, `docs/CONTRATO_API.md`, `docs/MANUAL_CONFIGURACION.md`, `docs/SINCRONIZACION.md`, `docs/MAPEO_GOOGLE_SHEETS.md`, `docs/PLAN_PRUEBAS.md`, `docs/VALIDACION_COPIA.md`: arquitectura, contrato, operación, configuración, pruebas y copia aislada.

`backend/app/domain.py`, `backend/app/api_models.py` y `backend/app/main.py` no requirieron cambios funcionales.
`mobile/lib/core/sync.dart` ya contenía cambios de compatibilidad en el worktree; esta ejecución no lo modificó.

## 9. Pruebas ejecutadas y resultados reales

Comandos ejecutados:

```powershell
cd backend
./.venv-validation/Scripts/python.exe -m pytest tests/test_operations.py -q -p no:cacheprovider --disable-warnings
./.venv-validation/Scripts/python.exe -m pytest tests -q -p no:cacheprovider --disable-warnings
```

Resultados:

- `test_operations.py`: 16 pruebas aprobadas.
- Suite backend completa: 60 pruebas aprobadas.

Las pruebas principales verifican los escenarios 1 y 2 con el proveedor sintético: replay original, cero lote nuevo, revisión intacta y estado posterior no revertido. También cubren CREATE/UPDATE, UUID reutilizado, reinicio simulado, timeout/reconciliación, revisión/estado y pestaña ausente.

## 10. Garantías reales

- Persistencia en Sheets, no SQLite ni memoria.
- Replay persistente después de reinicio simulado.
- Misma operación/contenido: resultado original.
- UUID reutilizado con contenido distinto: conflicto.
- Movimiento y registro en el mismo `batchUpdate`.
- `BSM_LAST_OP` permanece como compatibilidad.
- Pestaña ausente: lectura disponible y escritura cerrada.
- La huella incluye el ID de `BSM_Operaciones` solo cuando está preparada.

## 11. Limitaciones restantes

- El bloqueo local no garantiza deduplicación distribuida entre instancias.
- `batchUpdate` no ofrece compare-and-swap.
- Dos procesos/worker simultáneos sobre el mismo libro siguen siendo A-02.
- La pestaña necesita capacidad suficiente y mantenimiento operativo.

## 12. Procedimiento de copia aislada

1. Inspección dry-run: `python -m scripts.prepare_operations_log --target <ID_EXPLICITO>`.
2. Preparación: confirmar huella, respaldo y archivo nuevo con mantenimiento habilitado y escrituras normales apagadas.
3. Validación: comprobar ID y nueve encabezados exactos.
4. Sellado: `python -m scripts.sheets_admin review` y `seal`.
5. Desactivar mantenimiento y conservar escrituras apagadas hasta autorización.

No se ejecuta sobre Google Sheets real.

## 13. Cambios futuros en Render

- Mantener un único proceso/worker sobre el libro.
- Configurar `OPERATIONS_SHEET_NAME=BSM_Operaciones` solo si la pestaña está preparada.
- Montar el mapeo recién sellado.
- No habilitar escrituras hasta verificar `google.sheets.operaciones=true`.
- Resolver A-02 antes de aumentar workers o habilitar despliegues concurrentes.

## 14. Procedimiento de despliegue futuro

1. Preparar y sellar en copia aislada.
2. Revisar el diff y ejecutar pruebas backend.
3. Desplegar con `WRITES_ENABLED=false` y `ALLOW_SCHEMA_MAINTENANCE=false`.
4. Verificar `/health`, `/api/v1/diagnostico` y `google.sheets.operaciones`.
5. Cambiar `WRITES_ENABLED=true` solo con autorización.
6. Confirmar que el servicio usa un único worker.

## 15. Riesgo A-02 y medidas operativas pendientes

A-02 es la carrera lectura→escritura entre instancias simultáneas. Medidas actuales: un único proceso/worker, evitar despliegues concurrentes, no escalar workers y revisar la operación antes de reintentar. La solución distribuida real requiere un mecanismo de exclusión mutua fuera del proceso, todavía no implementado.
