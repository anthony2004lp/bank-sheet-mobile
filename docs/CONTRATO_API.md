# Contrato REST v1

`GET /health` confirma que el proceso está disponible. `GET /api/v1/status` comprueba preparación, huella y alcance del libro. Las rutas v1 requieren `X-API-Key`. La aplicación usa `X-BSM-Book` con el alcance recibido para que un cambio de libro en el mismo servidor rechace solicitudes posteriores. Swagger y OpenAPI se habilitan en desarrollo bajo la misma cabecera. Para acceder con navegador, usa un cliente de desarrollo que adjunte esa cabecera a la documentación y su JSON.

| Método | Ruta en `/api/v1` | Datos |
|---|---|---|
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

Con un mapeo de desactivación en fila, el movimiento conserva sus importes y su posición en Sheets. Los totales confirmados lo excluyen y la respuesta incluye `created_at`, `updated_at` o `deleted_at` según las acciones registradas. Restaurar conserva la última fecha de desactivación. Un registro histórico puede tener `fecha: null` y `periodo` contable cuando el libro carece de día exacto. Sigue contando en el balance general y en los totales por periodo. Los filtros por fechas exactas requieren fecha.

Las mutaciones devuelven `ok`, `operation_id`, `movimiento`, `revision` y `replay`. Alta devuelve 201 si aplica y 200 si es repetición. Los errores contienen `error.code`, `error.message`, `error.request_id` y `error.details`. Se distinguen credencial inválida, validación, conflicto, cuotas, acceso a Google y preparación del esquema. `Retry-After` indica espera cuando está disponible.
