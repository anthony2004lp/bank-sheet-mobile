# Auditoría previa a habilitar escrituras en producción — BankSheetMobile

**Fecha:** 27/12/2026  
**Modalidad:** auditoría técnica de solo lectura sobre código, configuración versionada y pruebas sintéticas locales.  
**Alcance:** backend FastAPI (`backend/app`), mapeo local (`backend/mapping.local.json`), configuración de Render (`render.yaml`), app Flutter (`mobile/lib`), pruebas (`backend/tests`, `mobile/test`) y evidencia/documentación del repositorio.  
**Restricciones respetadas:** no se modificó código, no se modificó Google Sheets, no se hicieron operaciones CRUD reales, no se cambió la configuración de Render, no se habilitó `WRITES_ENABLED` ni `ALLOW_SCHEMA_MAINTENANCE`, y no se ejecutaron pruebas destructivas. El único archivo creado es este informe.

---

## Veredicto

**NO habilitar todavía las escrituras en producción en el estado actual.**

El CRUD está implementado y la arquitectura de protección es sólida en varios frentes (autenticación, validación Pydantic, preservación de fórmulas, eliminación lógica, outbox móvil y confirmación antes de desactivar). Sin embargo, existe un **defecto Alto de idempotencia** confirmado experimentalmente: el servidor solo recuerda la última operación de cada fila (`BSM_LAST_OP`), por lo que un reintento tardío de un `DELETE` o `RESTORE` antiguo puede volver a aplicarse después de una operación posterior sobre el mismo movimiento. Además, la ventana lectura→escritura frente a ediciones manuales concurrentes no tiene compare-and-swap real en Google Sheets.

Antes de habilitar escrituras se recomienda corregir y cubrir con pruebas el hallazgo **A-01**, definir el control operativo de escritor único frente a **A-02**, y verificar en el entorno real el permiso Editor de la cuenta de servicio y el mapeo montado en Render (**M-01**). La habilitación debe hacerse después con el procedimiento de la sección 7 y la lista de comprobaciones de la sección 8.

---

## 1. Estado de cada endpoint

Todos los endpoints `/api/v1/*` están protegidos por `X-API-Key` mediante middleware; `/health` es público por diseño. En producción (`APP_ENV=production`) Swagger/OpenAPI están deshabilitados.

| Método y ruta | Estado | Comportamiento verificado | Observación |
|---|---|---|---|
| `GET /health` | Implementado | Devuelve `{"ok": true}` | Solo comprueba que el proceso está vivo; no valida Google ni escrituras. |
| `GET /api/v1/diagnostico` | Implementado | Devuelve estado de configuración y comprobaciones de solo lectura de Google, sin secretos ni datos financieros | Actualmente usa alcance OAuth de solo lectura si las escrituras están apagadas; no demuestra permiso Editor ni escritura real. |
| `GET /api/v1/status` | Implementado | Devuelve `ready`, huella de esquema, `book_scope`, flags de escritura/mantenimiento y límites de sincronización | Realiza una lectura completa del libro para calcular estado. |
| `GET /api/v1/catalogos` | Implementado | Devuelve categorías normalizadas, `allow_free` y versión | Se lee desde Sheets en cada consulta; cambios manuales del catálogo se reflejan. |
| `GET /api/v1/sync/snapshot` | Implementado | Devuelve foto completa con movimientos activos, papelera, catálogo, avisos, huella, `book_scope` y hora | Si supera `MAX_RESPONSE_BYTES`, responde `503 snapshot_limit`. |
| `GET /api/v1/movimientos` | Implementado | Listado paginado con filtros `fecha_desde`, `fecha_hasta`, `tipo`, `categoria`, `q`, `limit`, `offset`; devuelve `total_count` filtrado y `totals_scope="filtered"` | Solo incluye activos. Lectura fresca desde Sheets en cada llamada. |
| `GET /api/v1/movimientos/{identity}` | Implementado | Devuelve un movimiento activo por UUID v4 | Devuelve `404 not_found` si no existe o está en papelera. |
| `POST /api/v1/movimientos` | Implementado (sujeto a `WRITES_ENABLED`) | Crea movimiento en una fila vacía aprobada, copia fórmulas de plantilla y escribe solo campos mapeados + metadatos; `201` al aplicar, `200` en repetición | Hoy responde `503 writes_disabled` con el flag apagado. |
| `PATCH /api/v1/movimientos/{identity}` | Implementado (sujeto a `WRITES_ENABLED`) | Edición parcial con `operation_id` y `expected_revision`; escribe solo celdas mapeadas que cambian + `BSM_UPDATED_AT`/`BSM_LAST_OP` | Preserva fórmulas, columnas externas y campos no editables. |
| `DELETE /api/v1/movimientos/{identity}` | Implementado (sujeto a `WRITES_ENABLED` y aprobación de papelera) | Desactivación lógica en la misma fila: exige `If-Match` con revisión e `Idempotency-Key` UUID | Marca `BSM_ESTADO=INACTIVO`, `BSM_DELETED_AT` y `BSM_LAST_OP`; conserva importe, descripción, fórmulas y posición. |
| `GET /api/v1/papelera` | Implementado | Lista paginada de movimientos inactivos | Incluye los desactivados lógicamente y los archivados según estrategia del mapeo. |
| `POST /api/v1/papelera/{identity}/restaurar` | Implementado (sujeto a `WRITES_ENABLED` y aprobación de papelera) | Restaura exigiendo `operation_id` y `expected_revision`; devuelve el movimiento activo | Conserva `deleted_at`; no sobrescribe importe ni fórmulas. |
| `GET /api/v1/resumen` | Implementado | Totales de activos confirmados por rango opcional, con `balance_total` histórico de todos los activos | Los históricos sin día exacto usan `periodo` para agrupación mensual. |
| `POST /api/v1/sync/normalizar-ids` | Implementado (solo mantenimiento) | Asigna UUID a filas activas válidas sin `BSM_ID` en un lote y verifica el resultado | Hoy responde `503 maintenance_disabled`; requiere `ALLOW_SCHEMA_MAINTENANCE=true`, que debe permanecer apagado salvo ventana autorizada. |

No se encontraron endpoints CRUD faltantes. Los únicos flujos administrativos adicionales son el diagnóstico y la normalización de identificadores.

---

## 2. Operaciones CRUD implementadas

### 2.1 CRUD, eliminación lógica y recuperación

- **Alta:** `service.Ledger.apply("CREATE", ...)` valida campos con Pydantic, comprueba que el UUID no exista con contenido distinto, busca una fila vacía no reservada por la papelera, copia las fórmulas de plantilla que falten y escribe únicamente los campos de negocio mapeados y los metadatos técnicos. No escribe en columnas de fórmulas ni en columnas externas. El texto que empieza por `=` se envía como `stringValue`, no como fórmula (hay prueba sintética).
- **Consulta:** listado, detalle, catálogo, resumen y snapshot se calculan desde una lectura completa y fresca de Sheets. No hay caché de servidor que oculte cambios manuales; un cambio manual válido dentro de la región se refleja en la siguiente consulta/snapshot.
- **Edición:** `PATCH` requiere `expected_revision`; si la revisión no coincide con la leída, responde `409 revision_conflict`. Solo escribe las celdas mapeadas cuyo valor difiere y actualiza `BSM_UPDATED_AT`/`BSM_LAST_OP`. Conserva fórmulas, formato, validación, notas, columnas externas, `created_at` y el tipo original cuando este no cambia (por ejemplo, `Sueldo` se conserva si no se edita `tipo`).
- **Eliminación:** con el mapeo actual (`logical_delete: true`, `trash_approved: true`) es **eliminación lógica en la misma fila**:
  - `BSM_ESTADO` pasa a `INACTIVO`.
  - `BSM_DELETED_AT` recibe la marca UTC de desactivación.
  - `BSM_LAST_OP` recibe el token de operación.
  - No se borran importe, categoría, descripción, fórmulas ni columnas externas; la fila permanece en su posición.
- **Exclusión de consultas normales:** `read()` separa las filas en `active` y `archived` según `BSM_ESTADO`. `/movimientos`, `/movimientos/{id}`, `/resumen` y los totales usan solo `active`. `/papelera` y el snapshot usan `trash`/papelera. Una fila inactiva no aparece en el listado normal ni en el detalle activo y no suma en el balance.
- **Recuperación:** `POST /api/v1/papelera/{id}/restaurar` exige que el estado actual sea `papelera`, cambia `BSM_ESTADO` a `ACTIVO`, conserva `BSM_DELETED_AT` como última fecha de desactivación y conserva la revisión de campos. Vuelve a aparecer en consultas normales y en totales.
- **Protección contra doble eliminación:** una repetición inmediata con el mismo `Idempotency-Key` y misma revisión devuelve `replay: true` sin nuevo lote. Una eliminación con otra clave sobre un movimiento ya inactivo devuelve `409 state_conflict`. Una operación con el mismo ID pero distinta revisión/acción sobre la última operación devuelve `409 uncertain`.
- **Integridad histórica:** la eliminación lógica no vacía la fila ni mueve fórmulas; `created_at`, `updated_at` y los campos de negocio se conservan. Los guards de fórmulas verifican checksums de `Dashboard` y `Resumen_Mensual` en cada lectura. Existe también implementación de papelera física para otros mapeos (archivo JSON en hoja `BSM_Papelera` + limpieza/restauración atómica en lote), pero el mapeo local/producción esperado usa desactivación lógica.

**Límite importante:** la protección de idempotencia descrita solo mira `BSM_LAST_OP` de la fila. Si después de un `DELETE` se ejecuta un `RESTORE` (o viceversa), un reintento tardío de la operación antigua ya no coincide con `BSM_LAST_OP` y puede volver a aplicarse. Ver hallazgo A-01.

### 2.2 Integridad de Google Sheets

- **Fórmulas en inserciones:** el alta copia primero las fórmulas de la plantilla (`template_copy`) y luego escribe solo columnas de campos/metadatos; el mapeo valida que las columnas de fórmulas estén separadas de campos y columnas técnicas. Si la fila vacía ya contiene una fórmula en una columna de fórmula, se detecta en `precomputed` y no se sobrescribe. Hay prueba sintética de alta con fórmula y de edición que preserva fórmula.
- **Encabezados y columnas:** `grids()` lee y compara los encabezados exactos contra el mapeo; cualquier cambio de encabezado, huella estructural o checksum de fórmulas de resumen bloquea la operación con `503 schema_unprepared`. Las escrituras usan índices de columna derivados del mapeo validado.
- **Identificadores únicos:** `read()` rechaza UUID duplicados entre activos y papelera con detalle de filas. El alta rechaza un UUID existente con contenido distinto (`409 duplicate_id`) y exige UUID v4 válido.
- **Datos no editables:** las actualizaciones calculan diferencias y escriben solo celdas mapeadas modificadas; `PATCH` no puede tocar metadatos, fórmulas, columnas externas ni validaciones/formato porque no están en el modelo de entrada y las escrituras usan `userEnteredValue` sobre columnas concretas.
- **Consistencia con el mapeo:** las comprobaciones de huella ligan el mapeo al ID del libro, propiedades, hojas, rangos, protecciones, plantilla, fórmula de guardas y tamaño de la región. Un mapeo de otro libro o una estructura cambiada no pasa la verificación.
- **Cambios manuales:** al releer siempre desde Sheets, los cambios manuales válidos (importe, descripción, categoría, fecha, estado, orden de filas dentro de la región) se reflejan en las siguientes consultas. Las filas manuales sin `BSM_ID` se muestran como no editables con `local_key` efímera y aviso `missing_id`; para editarlas/eliminarlas primero hay que normalizarlas, lo que requiere mantenimiento.
- **Límites detectados:** las altas manuales fuera de la región aprobada (el mapeo local autoriza filas 5:599) no se leen y pueden quedar silenciosamente ignoradas si no llevan `BSM_ID`; si llevan `BSM_ID` fuera de la región, la lectura se bloquea. Tampoco se valida fórmula por fórmula en cada fila activa de la región: se valida la plantilla y los guards de hojas de resumen. Ver M-02 y B-02.

### 2.3 Seguridad

- **`X-API-Key`:** middleware aplica autenticación a toda ruta distinta de `/health` y `OPTIONS`. Usa comparación en tiempo constante (`hmac.compare_digest`), exige secreto de al menos 32 bytes y rechaza claves ausentes/incorrectas con `401 invalid_key`; si el servidor no tiene clave suficiente responde `503 auth_unconfigured`. Hay límite de intentos denegados por cliente y límite global de solicitudes autorizadas por minuto.
- **Validaciones Pydantic:** `Input` prohíbe campos extra y recorta espacios. `Fields`/`Create` validan fecha ISO estricta, tipo `Entrada`/`Salida`, categoría de 1 a 160 caracteres, importe positivo con hasta 10 enteros y 2 decimales sin notación científica/NaN/Infinity, descripción con límite de modelo y límite de servidor. `Patch`/`Version` exigen UUID de operación y revisión SHA-256 de 64 hex; los nulos inválidos terminan en `422`. `Delete` exige `If-Match` con patrón de revisión e `Idempotency-Key` UUID v4.
- **Protección de endpoints:** todas las rutas `/api/v1` están detrás del middleware; `/docs`, `/redoc` y `/openapi.json` están deshabilitados en producción. `X-BSM-Book` opcional permite rechazar solicitudes si el servidor apunta a otro libro (`409 different_book`).
- **Excepciones y respuestas:** `Problem`, errores de validación y `HTTPException` se traducen a JSON controlado con `code`, `message`, `request_id` y `details`; los errores inesperados devuelven `500 internal` genérico. Los logs registran solo `request_id`, estado y duración, sin cuerpos ni encabezados. Las pruebas verifican que el diagnóstico no expone clave, `SPREADSHEET_ID`, `private_key` ni `client_email`.
- **Credenciales:** no se encontraron credenciales en archivos versionados ni en el historial Git revisado (`git log --all --name-only`); solo aparecen `.env.example` y `key.properties.example`. `.gitignore` excluye `.env`, credenciales de servicio, mapeos locales, backups privados, keystores y `key.properties`. `.dockerignore` y `Dockerfile` copian únicamente `app` y `requirements.txt`; el contenedor corre como usuario no root. Existen archivos sensibles locales ignorados (`backend/.env`, `backend/service_account.json`, `backend/mapping.local.json`, `backend/validated-copy-rollback.private.json`), que no están en Git pero deben protegerse en disco. El panel de Render y el contenido real de sus variables no son verificables desde el repositorio.
- **CORS:** por defecto `CORS_ORIGINS=[]` no instala CORS, lo cual es seguro para la app móvil. Si se configura una lista sin `*`, se habilitan orígenes, métodos y cabeceras explícitas (`X-API-Key`, `X-BSM-Book`, `X-BSM-Reconcile`, `If-Match`, `Idempotency-Key`, `Content-Type`). Si se incluye `*`, el middleware no se instala (fallo cerrado, sin exposición wildcard).
- **Reintentos/duplicados:** las escrituras usan `num_retries=0` en Google y una sola llamada `batchUpdate`; los errores de red/cuota/5xx se convierten en `mutation_unconfirmed` y se confirma el resultado releyendo el libro. El punto débil es la falta de historial de operaciones por entidad (A-01).

### 2.4 Flutter

- **URL y transporte:** `Connection.parse` acepta HTTPS en release; solo permite HTTP local/privado en `kDebugMode`. Rechaza credenciales embebidas, query, fragmento, ruta distinta de `/` y texto no válido. No hay URL de Render hardcodeada: se configura en Ajustes. Android tiene `usesCleartextTraffic="false"`, `allowBackup="false"` y exclusión de backup/transferencia en `private_data.xml`.
- **`X-API-Key`:** Dio envía la clave en el encabezado base `X-API-Key`; la clave se valida (32–512 caracteres ASCII imprimibles) y se guarda en `FlutterSecureStorage`. Tras `/status` se fija `X-BSM-Book` con el `book_scope`; `followRedirects: false`.
- **Errores HTTP:** `LedgerApi.call` conserva códigos del backend y mapea timeouts, red, TLS, 401, 404, 5xx y códigos de Google a mensajes específicos. Respeta `Retry-After` numérico o fecha HTTP.
- **Estados de carga:** hay indicador global al sincronizar, spinner y bloqueo de botón en guardado de movimientos, bloqueo en Ajustes/Detalles, estados `syncing`, `saving`, `busy` y banner de error con reintento.
- **Reintentos y duplicados:** el outbox SQLite conserva operaciones y UUID estables; hay lease local, reintentos con backoff y `Retry-After`, sincronización periódica (90 s en primer plano, WorkManager 30 min y eventos de conectividad/ciclo de vida), reconciliación con `X-BSM-Reconcile`, y confirmación de alta/edición/eliminación/restauración contra la respuesta del servidor. Un timeout tras un alta conserva el UUID y evita crear otro registro (prueba `sync_test`).
- **Eliminación:** el botón `Desactivar` abre confirmación con detalle, impacto en balance y estilo destructivo; cancelar no encola nada y confirmar encola la desactivación (prueba de integración Android y prueba de widget). En la interfaz se muestra como “Desactivar” y en la papelera como “Restaurar”, coherente con la eliminación lógica.
- **Actualización tras editar/eliminar/restaurar:** la vista proyectada aplica la cola local inmediatamente y la sincronización posterior reemplaza la foto confirmada con el snapshot del servidor. Editar, desactivar y restaurar recargan el estado y actualizan la pantalla; los conflictos se muestran con comparación local/Sheets y acciones de resolución.
- **Limitación de validación:** no se ejecutó la prueba de integración en dispositivo/emulador en esta auditoría. La suite unitaria de Flutter sí pasó completa y `flutter analyze` no reportó incidencias.

---

## 3. Problemas críticos, altos, medios y bajos

### Críticos

No se identificó ningún hallazgo crítico en el sentido de ejecución no autenticada, exposición de credenciales en Git, sobrescritura de fórmulas por diseño o corrupción irreversible de datos. La eliminación es lógica y recuperable, y las escrituras están protegidas por flag apagado.

### Altos

**A-01 — Idempotencia incompleta: un reintento antiguo puede volver a aplicarse después de otra operación sobre el mismo movimiento.**  
**Dónde:** `backend/app/service.py` (`Ledger.apply`, comprobación de `last_op`) y `backend/app/domain.py` (`BSM_LAST_OP` único por fila).  
**Qué ocurre:** el servidor solo persiste y consulta la última operación de la fila. Si se ejecuta `DELETE(op1)` y luego `RESTORE(op2)`, un reintento tardío de `op1` ya no coincide con `BSM_LAST_OP`; como la revisión de campos no cambió, `DELETE(op1)` vuelve a pasar la validación de revisión/estado y se aplica de nuevo. Lo mismo puede ocurrir con un `RESTORE` antiguo después de una nueva desactivación. Se confirmó con un entorno sintético en memoria: tras `DELETE` + `RESTORE`, reenviar el `DELETE` antiguo devolvió `replay=False` y generó un nuevo lote de escritura.  
**Impacto:** un reintento de red tardío, un cliente API o un segundo dispositivo podría desactivar un movimiento recién restaurado o resucitar uno recién desactivado, contradiciendo la garantía de idempotencia y la prevención de doble eliminación. En la app de un solo dispositivo la cadena de dependencias reduce la probabilidad, pero no elimina el defecto del contrato del servidor.  
**Recomendación (no implementada):** persistir/verificar un historial de `operation_id` por entidad (o una tabla/hoja de operaciones) y rechazar cualquier UUID de operación ya utilizado, aunque no sea la última operación; añadir pruebas de replay antiguo tras `RESTORE`/`DELETE` y de revisión repetida.

**A-02 — Ventana de carrera lectura→escritura sin compare-and-swap distribuido.**  
**Dónde:** `backend/app/service.py` (`with LOCK`, `repo.read()`, `batch`, nueva lectura) y `backend/app/sheets.py` (`batch` sin condición atómica).  
**Qué ocurre:** el `RLock` solo serializa hilos dentro de un único proceso. La revisión se comprueba contra la lectura previa, pero Google Sheets no ofrece un `If-Match` atómico en `batchUpdate`: si un humano o otra instancia modifica la misma fila entre la lectura y el lote, la escritura de la app puede sobrescribir ese cambio y luego confirmar su propio resultado como válido, perdiendo el cambio manual. También dos instancias de Render o dos dispositivos pueden competir.  
**Impacto:** pérdida silenciosa de una edición manual concurrente o de otra instancia sobre campos mapeados. Está documentado en el repositorio que debe evitarse editar/ordenar durante envíos y mantener un solo trabajador, pero no está garantizado por el código.  
**Recomendación (no implementada):** mantener estrictamente una única instancia/proceso y un único dispositivo escritor, bloquear la edición manual durante sincronizaciones, y evaluar un mecanismo de coordinación/lease en Sheets o una política operativa explícita. Si no se puede garantizar escritor único, este riesgo debe tratarse como bloqueante.

### Medios

**M-01 — El diagnóstico de solo lectura no demuestra permiso de escritura ni la estrategia de papelera del mapeo montado en Render.**  
**Dónde:** `backend/app/sheets.py` (`Google.__init__` usa `spreadsheets.readonly` cuando `writes_enabled` y `allow_schema_maintenance` están en `false`) y `diagnostico` en `backend/app/main.py`.  
**Qué ocurre:** el diagnóstico actual confirma autenticación y lectura, pero no puede detectar que la cuenta de servicio tenga solo permiso Lector en lugar de Editor. Al habilitar `WRITES_ENABLED`, el cliente solicitará el alcance completo y podría fallar el primer lote con `google_permission`. Tampoco expone `logical_delete`/`trash_approved`; si el archivo montado en `/etc/secrets/mapping.local.json` no tiene la estrategia de papelera aprobada, `DELETE`/`RESTORE` responderán `503 trash_disabled`.  
**Impacto:** falsa sensación de preparación y fallos en la primera operación de escritura, sin corrupción si los guards fallan cerrado.  
**Recomendación:** verificar manualmente que la cuenta de servicio es Editor del libro exacto y que el mapeo montado en Render es el mapeo sellado con `logical_delete=true`, `trash_approved=true`, `formula_guards` y huella vigente; hacer una prueba de escritura controlada en copia aislada antes de producción.

**M-02 — Límites de reflexión de cambios manuales fuera de la región/identificadores.**  
**Dónde:** `mapping.local.json` (`first_row=5`, `last_row=599`), `Sheets.read()` y `grids()`.  
**Qué ocurre:** solo se lee la región aprobada. Un alta manual dentro de la región sin `BSM_ID` se muestra pero no se puede editar/eliminar hasta normalizar IDs (mantenimiento apagado). Un alta manual fuera de la región sin `BSM_ID` se ignora silenciosamente; si lleva `BSM_ID`, bloquea la lectura.  
**Impacto:** el usuario puede creer que una fila manual “no aparece” o que puede editarla desde la app sin una ventana de normalización.  
**Recomendación:** documentar/operar las altas manuales únicamente dentro de la región aprobada, ejecutar normalización solo en ventana autorizada y revisar el mapeo si se requiere ampliar la región.

**M-03 — Cobertura de pruebas insuficiente para los riesgos específicos de escritura.**  
**Dónde:** `backend/tests`, `mobile/test`, `mobile/integration_test`.  
**Qué ocurre:** las suites actuales son buenas para CRUD sintético, seguridad, diagnóstico y sincronización básica, pero no cubren replay antiguo tras otra operación, concurrencia/edición manual durante escritura, ni el mapeo real con etiquetas `Ingreso`/`Sueldo` y los checksums de fórmulas de producción. La evidencia local de `VALIDACION_COPIA.md` documenta alta/edición/desactivación en una copia, pero no restauración real ni reintentos antiguos; la prueba `integration_test` no se ejecutó en esta auditoría.  
**Impacto:** el defecto A-01 no habría sido detectado por la suite existente.  
**Recomendación:** agregar pruebas de regresión para A-01/A-02 y repetir el flujo completo (incluida restauración) sobre una copia aislada antes de producción.

### Bajos

**B-01 — `GET /api/v1/diagnostico` no toma el `LOCK` global durante toda la lectura.**  
**Dónde:** `backend/app/main.py`, línea de `checks = repo().diagnose()`: `repo()` toma el lock solo para crear/obtener el repositorio y lo libera antes de `diagnose()`.  
**Impacto:** con escrituras activas, un diagnóstico concurrente podría observar un estado transitoriamente intermedio; es de solo lectura y no modifica datos.  
**Recomendación:** envolver la lectura de diagnóstico en el mismo mecanismo de serialización que `state()`/`Ledger.apply` cuando se habilite escritura.

**B-02 — No se verifica fórmula por fila en columnas de fórmula de la región de movimientos.**  
**Dónde:** `Sheets.grids()` valida que la plantilla tenga fórmulas; `Sheets.decode()` rechaza fórmulas en campos editables; los `formula_guards` cubren `Dashboard` y `Resumen_Mensual`, no cada fila de `Movimientos`.  
**Impacto:** si alguien reemplaza manualmente una fórmula de fila por un valor fijo, la API puede seguir leyendo y escribiendo sin bloquear, aunque los totales de Sheets diverjan de los de la API. Las escrituras de la app no sobrescriben esas columnas.  
**Recomendación:** validar checksums/estructura de fórmulas por fila o añadir una comprobación de conciliación de totales antes de operar.

**B-03 — Un `PATCH` sin cambios de campos sigue actualizando `BSM_UPDATED_AT` y `BSM_LAST_OP`.**  
**Dónde:** `service.Ledger.apply` y `requests()` para `UPDATE`.  
**Impacto:** ruido de metadatos y una operación de escritura innecesaria si un cliente envía solo `operation_id`/`expected_revision`; no afecta saldos ni fórmulas.  
**Recomendación:** rechazar o tratar como repetición/no-op un `PATCH` sin campos modificados.

**B-04 — Archivos sensibles locales permanecen en el workspace aunque estén ignorados por Git.**  
**Dónde:** `backend/.env`, `backend/service_account.json`, `backend/mapping.local.json`, `backend/validated-copy-rollback.private.json`, `mobile/android/key.properties` y keystore local de firma.  
**Impacto:** no hay evidencia de exposición en Git ni en la imagen Docker, pero un equipo compartido o un respaldo local mal protegido podría exponer credenciales o la copia privada.  
**Recomendación:** restringir permisos, no incluirlos en respaldos no cifrados y rotar credenciales si se sospecha acceso.

**B-05 — Calidad de pruebas: advertencia por `pytest.raises(..., match="")` y avisos de dependencias.**  
**Dónde:** `backend/tests/test_ledger.py` (`test_external_edit_and_reorder`).  
**Impacto:** la aserción de mensaje vacío siempre pasa y no verifica el código de error; los warnings de `pyparsing`/Starlette son de dependencias, no fallos funcionales.  
**Recomendación:** sustituir por aserción de `Problem.code` esperado y actualizar dependencias cuando se autorice.

---

## 4. Riesgos de habilitar escrituras

1. **Replay de operaciones antiguas (A-01):** hoy un reintento tardío de `DELETE`/`RESTORE` puede cambiar el estado después de una operación posterior. Es el principal bloqueo técnico.
2. **Pérdida de cambios manuales concurrentes (A-02):** Google Sheets no ofrece CAS atómico; el protocolo depende de escritor único y de no editar/ordenar durante la sincronización. Debe existir una regla operativa estricta o coordinación adicional.
3. **Permisos y alcance OAuth no verificados por el diagnóstico (M-01):** el diagnóstico con escrituras apagadas usa alcance de solo lectura y no prueba que la cuenta de servicio pueda escribir.
4. **Exposición de la API de escritura:** cualquier portador de `APP_API_KEY` puede crear, editar, desactivar, restaurar y (si se habilita mantenimiento) normalizar IDs. La clave es única y no hay usuarios/roles diferenciados; si se filtra, el impacto pasa de lectura a modificación del libro. Mantener HTTPS, clave robusta, rotación y no exponerla en logs.
5. **Fallo de estructura/fórmulas durante la ventana de escritura:** si cambian encabezados, huella, plantilla o checksums de `Dashboard`/`Resumen_Mensual`, las escrituras fallan cerradas con `schema_unprepared`; es seguro para integridad pero puede bloquear la app hasta resellar el mapeo. No editar estructura ni fórmulas durante la operación.
6. **Resultados inciertos y cuotas de Google:** los timeouts/429/5xx de escritura se reportan como `mutation_unconfirmed`; la app debe reconciliar antes de reintentar. Cada lectura de estado/snapshot/diagnóstico recorre el libro y los guards, por lo que un uso intensivo puede acercarse a cuotas de Google.
7. **Dependencia de la app/cola:** escrituras offline quedan en SQLite local; desinstalar/borrar datos antes de sincronizar pierde la cola. La restauración de un borrado manual directo en Sheets no se hace por la papelera de la app: requiere historial de versiones de Google.
8. **Alcance de la región aprobada (M-02):** filas manuales fuera de 5:599 no se reflejan; filas sin UUID requieren normalización con mantenimiento, que no debe quedar encendido de forma permanente.
9. **Auditoría histórica limitada:** `BSM_LAST_OP` solo conserva la última operación; no hay historial completo de cambios por fila. Para trazabilidad forense habría que complementar con logs/versiones de Sheets o un registro de operaciones.

---

## 5. Pruebas realizadas y resultados

Todas las pruebas ejecutadas fueron sintéticas/locales, sin acceso a Google Sheets real, sin variables de producción y sin escrituras destructivas.

| Prueba | Comando/entorno | Resultado |
|---|---|---|
| Backend unitarias/integración con dobles sintéticos (`SyntheticGoogle`, `TestClient`, `monkeypatch`) | `backend/.venv-validation/Scripts/python.exe -m pytest -q -p no:cacheprovider --disable-warnings` | **44 passed**, 0 fallidas. En la primera ejecución se observaron 11 warnings (deprecaciones de `pyparsing`/Starlette y `pytest.raises(match="")`), no errores. El `.venv` normal no tenía `pytest`; se usó `.venv-validation`. |
| Flutter unitarias/widget | `flutter test` en `mobile` | **9 passed**, 0 fallidas. |
| Análisis estático Flutter | `flutter analyze` en `mobile` | **No issues found!** |
| Reproducción sintética adicional de idempotencia | Script efímero por `stdin` con `SyntheticGoogle` en memoria: `DELETE` → `RESTORE` → reenvío del `DELETE` antiguo | **Confirmado el defecto A-01:** el tercer envío se aplicó con `replay=False` y un nuevo lote de escritura. No modificó archivos ni servicios externos. |
| Pruebas no ejecutadas por restricciones | `integration_test` en dispositivo/emulador, cualquier llamada a `/api/v1/*` de producción, cualquier escritura real en Sheets, pruebas destructivas y migración/normalización | No ejecutadas. La evidencia local existente (`docs/VALIDACION_COPIA.md`, `evidencia-banksheet/verificacion.json`) reporta alta/edición/desactivación en una copia autorizada, pero no fue reejecutada ni cubre restauración/reintentos antiguos. |

Cobertura verificada por las pruebas existentes: importes y precisión, suma exacta, alta con plantilla y texto `=literal`, edición preservando fórmulas/columnas, reconciliación de alta, eliminación lógica y restauración, edición manual/reordenamiento, esquema inválido y normalización, autenticación y errores HTTP de Google, diagnóstico sin secretos, seguridad de endpoints, SQLite/outbox, snapshot incompleto, reintento con el mismo UUID, cambio de libro, carga de connection/HTTPS y confirmación de desactivación en UI/integration test.

---

## 6. Variables de entorno que deberán modificarse posteriormente

La configuración versionada en `render.yaml` declara `APP_ENV=production`, `WRITES_ENABLED=false`, `ALLOW_SCHEMA_MAINTENANCE=false`, `SHEET_MAPPING_PATH=/etc/secrets/mapping.local.json`, `GOOGLE_TIMEOUT_SECONDS=20`, y deja `APP_API_KEY`, `GOOGLE_CREDS_JSON` y `SPREADSHEET_ID` como secretos (`sync: false`). El panel real de Render no fue consultado; debe confirmarse en el diagnóstico desplegado.

| Variable | Valor actual esperado | Cambio posterior autorizado | Notas |
|---|---|---|---|
| `WRITES_ENABLED` | `false` | **`true`**, solo tras corregir A-01, verificar M-01 y ejecutar el procedimiento seguro | Único cambio funcional necesario para habilitar CRUD de escritura. Aplica tras redeploy/reinicio de Render. |
| `ALLOW_SCHEMA_MAINTENANCE` | `false` | **Mantener `false`** | No habilitar para escrituras normales; solo ventana excepcional de normalización de IDs, con backup y autorización separada. |
| `APP_ENV` | `production` | Mantener `production` | Mantiene Swagger/OpenAPI deshabilitados. |
| `APP_API_KEY` | Secreto existente (>=32 bytes) | Mantener; rotar solo por política/incidente | No cambiar simultáneamente con la habilitación salvo necesidad; actualizar la app si se rota. |
| `GOOGLE_CREDS_JSON` | Credencial de cuenta de servicio existente | Mantener | La cuenta debe tener permiso **Editor** sobre el libro; actualmente el diagnóstico usa alcance readonly. |
| `SPREADSHEET_ID` | ID del libro de producción | Mantener | Debe ser el libro exacto para el que se selló el mapeo. No imprimir el valor en logs. |
| `SHEET_MAPPING_PATH` | `/etc/secrets/mapping.local.json` | Mantener | Verificar que el contenido montado es el mapeo sellado con `logical_delete=true`, `trash_approved=true` y `formula_guards` vigentes. |
| `GOOGLE_TIMEOUT_SECONDS` | `20` | Mantener | Valor razonable; si se cambia, hacerlo fuera de la ventana de habilitación. |
| `SHEET_NAME`, `CATALOG_SHEET_NAME`, `TRASH_SHEET_NAME` | Valores por defecto (`Movimientos`, `Catalogos`, `BSM_Papelera`) | Mantener | Deben coincidir con el mapeo; no cambiarlos junto con la habilitación. |
| `CORS_ORIGINS` | `[]` (no configurado en `render.yaml`) | Mantener vacío para móvil; si se agrega, usar orígenes explícitos sin `*` | No es necesario para la app Flutter. |
| `MAX_ROWS`, `MAX_DESCRIPTION`, `MAX_RESPONSE_BYTES`, `MAX_SYNC_ATTEMPTS`, `MAX_SYNC_BACKOFF_SECONDS` | Valores por defecto | Mantener | No forman parte de la habilitación. |

**Resumen:** para habilitar escrituras normales solo debe cambiarse `WRITES_ENABLED` de `false` a `true`; `ALLOW_SCHEMA_MAINTENANCE` debe permanecer en `false`. Cualquier otro cambio debe justificarse y probarse por separado.

---

## 7. Procedimiento seguro para habilitar escrituras

Este procedimiento es una recomendación para después de la autorización expresa; no se ejecutó ninguna acción de escritura ni de configuración.

1. **Cerrar prerequisitos técnicos:** corregir A-01 (historial/validación de `operation_id` por entidad) y añadir pruebas de replay antiguo tras `DELETE`/`RESTORE`; definir y documentar la política de escritor único frente a A-02. Sin esto, no habilitar.
2. **Validar en copia aislada:** ejecutar el flujo completo sobre una copia autorizada con el mapeo real: alta, consulta, edición, desactivación, listado de papelera, restauración, reintento del mismo request, replay antiguo, edición manual concurrente y verificación de fórmulas/formatos/totales. Conservar backup y evidencia.
3. **Preparar producción:** crear o confirmar punto de restauración/versión histórica del libro de producción; confirmar que la cuenta de servicio es **Editor** del libro exacto; confirmar que `SHEET_MAPPING_PATH` monta el mapeo sellado correcto; confirmar una sola instancia/proceso de Render (`workers=1`) y que no hay ediciones manuales ni otros procesos escribiendo.
4. **Fijar línea base:** con `WRITES_ENABLED=false` y `ALLOW_SCHEMA_MAINTENANCE=false`, consultar `/health`, `/api/v1/diagnostico` y `/api/v1/status` (solo lectura) y registrar `ok`, `structure_ready`, `writes_enabled`, `maintenance_enabled`, huella y `book_scope`. Verificar que sigue `writes_enabled=false` antes de tocar Render.
5. **Cambiar solo el flag de escritura:** en Render, cambiar únicamente `WRITES_ENABLED` a `true`, manteniendo `ALLOW_SCHEMA_MAINTENANCE=false`; desplegar/reiniciar y esperar a que el servicio esté estable. No cambiar `GOOGLE_CREDS_JSON`, `SPREADSHEET_ID`, mapeo ni estructura del libro en la misma ventana.
6. **Verificación posterior inmediata (solo lectura):** comprobar `/health`, `/api/v1/diagnostico` (`writes_enabled=true`, `maintenance_enabled=false`, `ok=true`, `structure_ready=true`, `error=null`), `/api/v1/status` (`ready=true`, `book_scope` estable) y revisar logs de Render sin secretos. Confirmar que no hay errores de permiso ni de esquema.
7. **Prueba canaria controlada y autorizada:** con una ventana sin ediciones manuales y desde un único dispositivo/cliente, crear un movimiento de prueba autorizado en la región, verificar fila/columnas/fórmulas/ID/timestamps, editarlo, desactivarlo, verificar que desaparece de consultas/totales y aparece en papelera, y restaurarlo si el procedimiento autorizado lo permite. Verificar conciliación de fórmulas globales y totales de Sheets versus API. Si la prueba produce ambigüedad, no reintentar a ciegas: seguir el flujo de reconciliación/conflicto y revisar el libro.
8. **Operación controlada:** mantener un único escritor, evitar editar/ordenar el libro durante sincronizaciones, no habilitar mantenimiento salvo normalización autorizada con backup, vigilar cuotas/errores y conservar la app actualizada. Si aparece un comportamiento anómalo, volver inmediatamente `WRITES_ENABLED=false` (redeploy), detener la sincronización de dispositivos y revisar la cola antes de cualquier restauración.
9. **Rollback de datos:** si se requiere restaurar el contenido del libro, primero desactivar escrituras, revisar/contener las colas pendientes de los dispositivos y restaurar desde el historial de versiones de Google o el backup verificado; después revalidar huella y UUID antes de reactivar.

---

## 8. Lista de comprobaciones posteriores

### Antes de habilitar (precondiciones)

- [ ] Hallazgo A-01 corregido y cubierto por pruebas de replay antiguo tras `DELETE`/`RESTORE`.
- [ ] Política de escritor único/no edición manual durante sincronización definida para A-02, o mitigación implementada.
- [ ] Cuenta de servicio con permiso **Editor** verificado fuera del diagnóstico readonly.
- [ ] Mapeo montado en Render confirmado con `logical_delete=true`, `trash_approved=true`, `formula_guards` y huella vigente.
- [ ] Backup/versión histórica del libro de producción disponible y restauración de prueba validada en copia.
- [ ] Suites backend y Flutter en verde; flujo completo probado en copia incluyendo restauración y conflictos.
- [ ] `WRITES_ENABLED=false` y `ALLOW_SCHEMA_MAINTENANCE=false` confirmados antes de la ventana.

### Después de habilitar (verificación)

- [ ] `/health` responde 200 y `/api/v1/diagnostico` devuelve `ok=true`, `mapping_configured=true`, `authenticated=true`, `spreadsheet_accessible=true`, `structure_ready=true`, `error=null`, `writes_enabled=true`, `maintenance_enabled=false`.
- [ ] `/api/v1/status` devuelve `ready=true` y `book_scope` estable; `/sync/snapshot` devuelve foto completa sin errores.
- [ ] Alta: el movimiento aparece en `GET /movimientos` y detalle; ocupa fila vacía aprobada; `BSM_ID` único; fórmulas `ID`/`Impacto Neto`/`Saldo Acum.` intactas; columnas externas preservadas; importe/fecha/periodo/tipo/categoría correctos.
- [ ] Edición: solo cambian celdas editadas; `BSM_CREATED_AT` se conserva; `BSM_UPDATED_AT` y `BSM_LAST_OP` se actualizan; fórmulas, formatos, validaciones y columnas externas permanecen.
- [ ] Eliminación lógica: `BSM_ESTADO=INACTIVO`, `BSM_DELETED_AT` con timestamp UTC, importe/descripción/fórmulas permanecen; desaparece de listado/detalle activo y de totales; aparece en `/papelera`; segundo intento con otra operación devuelve conflicto y no elimina dos veces.
- [ ] Restauración: vuelve a `ACTIVO`, conserva `deleted_at`, reaparece en listado/totales y sale de papelera; un reintento antiguo de `DELETE`/`RESTORE` es rechazado por A-01 corregido.
- [ ] Idempotencia: repetir exactamente el mismo alta/edición/eliminación/restauración devuelve `replay=true` y no crea un nuevo lote; un resultado incierto se reconcilia sin duplicar.
- [ ] Cambios manuales: una edición manual válida dentro de la región se refleja tras refrescar/sincronizar; fila manual sin ID aparece como no editable con aviso; normalización solo se ejecuta en ventana autorizada con mantenimiento temporal.
- [ ] Flutter: URL HTTPS de Render, `X-API-Key` enviada correctamente, errores HTTP/sin red manejados, indicadores de carga, reintentos con el mismo UUID, confirmación de desactivación con cancelación sin efecto y refresco de UI después de editar/eliminar/restaurar.
- [ ] Seguridad: respuestas y logs sin claves/credenciales; CORS sin wildcard; `/docs` y `/openapi.json` no expuestos en producción; límites de tasa y tamaño de cuerpo activos.
- [ ] Operación: sin errores de cuota/permiso/esquema en Render, sin ediciones manuales concurrentes, respaldo conservado, `ALLOW_SCHEMA_MAINTENANCE=false` y procedimiento de rollback listo.

---

## Anexo: referencias principales revisadas

- Backend: `backend/app/main.py`, `backend/app/service.py`, `backend/app/sheets.py`, `backend/app/domain.py`, `backend/app/api_models.py`, `backend/app/config.py`, `backend/app/security.py`, `backend/app/serve.py`.
- Configuración/mapeo: `backend/mapping.local.json`, `backend/mapping.example.json`, `render.yaml`, `backend/Dockerfile`, `backend/.dockerignore`, `backend/requirements.in`.
- Pruebas: `backend/tests/test_ledger.py`, `backend/tests/test_logical_delete.py`, `backend/tests/test_diagnostics.py`, `backend/tests/conftest.py`, `mobile/test/sync_test.dart`, `mobile/test/store_test.dart`, `mobile/integration_test/offline_flow_test.dart`.
- Flutter: `mobile/lib/core/sync.dart`, `mobile/lib/core/store.dart`, `mobile/lib/core/controller.dart`, `mobile/lib/core/movement.dart`, `mobile/lib/features/movements.dart`, `mobile/lib/features/common.dart`, `mobile/lib/features/settings.dart`, `mobile/lib/main.dart`, `mobile/lib/app.dart`, `mobile/android/app/src/main/AndroidManifest.xml`, `mobile/android/app/src/main/res/xml/private_data.xml`.
- Documentación/evidencia local: `docs/CONTRATO_API.md`, `docs/MAPEO_GOOGLE_SHEETS.md`, `docs/SINCRONIZACION.md`, `docs/MANUAL_CONFIGURACION.md`, `docs/PLAN_PRUEBAS.md`, `docs/VALIDACION_COPIA.md`, `evidencia-banksheet/verificacion.json`.
