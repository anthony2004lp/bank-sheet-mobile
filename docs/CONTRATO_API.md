# Contrato REST v1

`GET /health` confirma que el proceso está disponible. `GET /api/v1/status` comprueba preparación, huella, modo (`bsm_mode`) y alcance del libro. Las rutas v1 requieren `X-API-Key`. La aplicación usa `X-BSM-Book` con el alcance recibido para que un cambio de libro en el mismo servidor rechace solicitudes posteriores. Swagger y OpenAPI se habilitan en desarrollo bajo la misma cabecera. Para acceder con navegador, usa un cliente de desarrollo que adjunte esa cabecera a la documentación y su JSON.

| Método | Ruta en `/api/v1` | Datos |
|---|---|---|
| GET | `/diagnostico` | Diagnóstico autenticado: fuente de credencial, variables clave, acceso a Google y pestañas; no devuelve secretos ni datos financieros |
| GET | `/movimientos` | `fecha_desde`, `fecha_hasta`, `tipo`, `categoria`, `q`, `limit` y `offset` opcionales |
| GET | `/movimientos/{id}` | UUID v4 del movimiento activo |
| POST | `/movimientos` | UUID v4 de entidad y operación, fecha ISO, tipo, categoría, importe decimal en texto y descripción opcional |
| PATCH | `/movimientos/{id}` | UUID de operación, revisión esperada y campos editables que cambian |
| DELETE | `/movimientos/{id}` | Desactiva el movimiento. Usa `If-Match` con la revisión y `Idempotency-Key` con el UUID de operación |
| GET | `/papelera` | Devuelve los movimientos inactivos. `limit` y `offset` son opcionales |
| POST | `/papelera/{id}/restaurar` | UUID de operación y revisión esperada |
| GET | `/catalogos` | Categorías por tipo, permiso para categoría libre y versión |
| GET | `/resumen` | Entradas, salidas, neto, cantidad y agrupaciones confirmadas. Fechas inclusivas opcionales |
| GET | `/sync/snapshot` | Foto completa acotada con movimientos, papelera, catálogo, avisos, huella y hora UTC |
| POST | `/sync/normalizar-ids` | Asigna UUID a filas válidas con mantenimiento habilitado |

Los listados devuelven total filtrado y siguiente offset. `/resumen` incluye el balance confirmado histórico en `balance_total`, incluso si se filtra el periodo. Los importes de JSON usan cadenas como `"4.50"`. Una fila manual sin identidad se muestra con `id: null` y una clave local efímera para la foto.

Tras una interrupción de resultado incierto, envía el mismo UUID con `X-BSM-Reconcile: true`. La API solo confirma el resultado verificable. Si falta evidencia, responde con conflicto para que se revise el libro antes de emitir otra mutación.

La idempotencia es persistente en la pestaña técnica seleccionada por `BSM_MODE`: `BSM_Operaciones` en producción y `BSM_Operaciones_Pruebas` en test. Cada `operation_id` de `CREATE`, `UPDATE`, `DELETE` y `RESTORE` queda registrado junto con el movimiento, la acción, la huella del contenido, la revisión esperada, la revisión y estado resultantes, el movimiento resultante y la hora UTC. El registro se anexa en el mismo `batchUpdate` que aplica la mutación. Una repetición con el mismo UUID y contenido devuelve la respuesta original con `replay: true`, aunque después se hayan aplicado otras operaciones sobre el movimiento, y no genera un lote nuevo. Reutilizar el UUID con otro movimiento responde `409 operation_reused`; con otra acción, revisión o contenido responde `409 operation_mismatch`. Si el libro no tiene preparada la pestaña del registro, las escrituras fallan cerradas con `503 operations_unprepared`; las lecturas existentes siguen disponibles.

El `batchUpdate` garantiza atomicidad dentro de una solicitud, no exclusión mutua entre solicitudes concurrentes. El proceso usa un bloqueo local de una instancia para serializar el flujo; no ofrece una garantía distribuida entre varias instancias de Render. Mantén un solo proceso/worker sobre el libro hasta resolver A-02. Si se habilitan dos procesos simultáneos, la deduplicación distribuida global sigue siendo una limitación pendiente y el operador debe evitar esa configuración.

Con un mapeo de desactivación en fila, el movimiento conserva sus importes y su posición en Sheets. Los totales confirmados lo excluyen y la respuesta incluye `created_at`, `updated_at` o `deleted_at` según las acciones registradas. Restaurar conserva la última fecha de desactivación. Un registro histórico puede tener `fecha: null` y `periodo` contable cuando el libro carece de día exacto. Sigue contando en el balance general y en los totales por periodo. Los filtros por fechas exactas requieren fecha.

Las mutaciones devuelven `ok`, `operation_id`, `movimiento`, `revision` y `replay`. Alta devuelve 201 si aplica y 200 si es repetición. Los errores contienen `error.code`, `error.message`, `error.request_id` y `error.details`. Se distinguen credencial inválida (`invalid_key`, `auth_unconfigured`), validación, conflicto (`revision_conflict`, `state_conflict`, `operation_reused`, `operation_mismatch`, `uncertain`), cuotas (`rate_limit`, `google_quota`), acceso a Google y preparación del esquema u operaciones (`schema_unprepared`, `operations_unprepared`). `Retry-After` indica espera cuando está disponible.

`GET /api/v1/diagnostico` requiere `X-API-Key` y siempre responde 200 con `ok`, `configuration`, `google` y `error`. Permite separar configuración del servidor, autenticación con Google, permisos sobre el libro, pestañas faltantes (incluida `google.sheets.operaciones`), estructura del mapeo y escrituras deshabilitadas sin exponer `GOOGLE_CREDS_JSON`, rutas privadas, tokens, `SPREADSHEET_ID` ni contenido del libro.

Códigos específicos de Google y configuración: `google_unconfigured` (falta `SPREADSHEET_ID` o credencial; `details.reason` indica cuál), `google_credentials_invalid` (JSON o archivo de credencial inválido), `google_auth` (Google rechazó la autenticación de la cuenta de servicio), `google_permission` (la cuenta no tiene permiso Editor sobre el libro), `google_api_disabled` (API de Google Sheets deshabilitada), `google_spreadsheet_not_found` (libro inexistente o inaccesible), `google_sheet_missing` (pestaña requerida ausente; `details.missing`), `google_read_error` / `google_write_error` (lectura u operación rechazada sobre rangos configurados), `google_unavailable` (conectividad o error temporal de Google) y `google_quota` (límite de solicitudes). El código legado `google_access` se conserva en la app para respuestas de servidores anteriores.

Si `GOOGLE_CREDS_JSON` tiene contenido, el servidor la usa con prioridad sobre `GOOGLE_CREDS_PATH`. Un valor vacío o solo con espacios equivale a ausente.
