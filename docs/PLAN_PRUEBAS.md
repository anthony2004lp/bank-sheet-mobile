# Validación final pendiente de autorización

La secuencia prevista es sintética local, copia aislada de Google Sheets, Android y Render apuntando a esa copia. El libro personal y producción requieren otra autorización.

## Ejecución propuesta

```powershell
cd backend
.\.venv\Scripts\python.exe -m pip install --require-hashes -r requirements-dev.txt
.\.venv\Scripts\python.exe -m pytest
cd ../mobile
flutter pub get
flutter test
flutter test integration_test -d <ID_DEL_DISPOSITIVO>
```

Los fixtures de Python inyectan un adaptador en el proceso de prueba. Las pruebas Dart de almacenamiento y sincronización usan SQLite temporal y respuestas remotas sintéticas. La prueba Android usa caché inyectada y sincronización automática apagada. Para Sheets, utiliza el contenido de `backend/tests/fixtures/copy-layout.json` en una copia explícitamente autorizada. Configura manualmente el formato de fecha e importe según la variante que se vaya a validar. Guarda evidencia de conciliación, copia de seguridad y reportes redactados.

| Caso | Comprobación prevista |
|---|---|
| P01 | Exactitud de sumas, importes positivos, rechazo de cero, precisión excesiva y valores especiales |
| P02 | Alta por UUID y consulta con filtros, paginación y desempate estable |
| P03 | Edición de las celdas mapeadas con fórmulas y campos externos intactos |
| P04 | Cancelar conserva el estado. Confirmar traslada una vez y restaurar recupera identidad y saldo |
| P05 | Alta, edición, borrado y restauración offline. Cada acción aparece como pendiente hasta confirmar |
| P06 | Cerrar o interrumpir el envío y recuperar el mismo UUID de operación al reabrir |
| P07 | Doble envío, pérdida de respuesta tras aplicar y revisión del caso ambiguo |
| P08 | Alta manual sin UUID, cambio, ordenamiento y baja externa tras refrescar |
| P09 | Base modificada o fila ausente. Comparar, conservar, editar o recrear. Otra entidad sigue sincronizando |
| P10 | Una foto incompleta, inválida o sobredimensionada conserva la anterior y la cola |
| P11 | Catálogo estricto, categoría histórica, encabezados alterados, UUID duplicado y normalización autorizada |
| P12 | Credencial ausente o incorrecta, tamaño de petición, HTTPS de release, registros y APK sin claves, texto con signo igual |
| P13 | Render al reactivarse, cuota con Retry-After, timeout, error 5xx y recuperación sin duplicados |
| P14 | Balance de más de 200 movimientos, mes e intervalo, tendencias y proyectados separados |
| P15 | En la copia, verificar fórmulas, tipos, formato, validación, rangos y hojas auxiliares antes y después |
| P16 | APK y dispositivo con español, navegación, tema, caché offline, red móvil o Wi-Fi y regreso a conexión |
| P17 | Dry-run, huella de aplicación, repetición de migración, conservación de la cola en actualización SQLite y restauración de la copia |

Registra cada caso como aprobado, fallido, bloqueado o pendiente, con el entorno, el comando y evidencia sin credenciales. Para los casos manuales, conserva únicamente datos sintéticos en capturas y comparaciones.

## Pruebas automatizadas A-01

La suite `backend/tests/test_operations.py` cubre:

| Caso | Comprobación |
|---|---|
| A01-01 | `DELETE` antiguo después de `RESTORE`: replay original, cero lote nuevo y estado activo posterior intacto |
| A01-02 | `RESTORE` antiguo después de `DELETE`: replay original, cero lote nuevo y estado papelera posterior intacto |
| A01-03/04 | Repetición inmediata de `DELETE` y `RESTORE` |
| A01-05/06 | Repetición inmediata de `CREATE` y `UPDATE`, incluida una actualización anterior |
| A01-07 | Reutilización del UUID con otro movimiento, acción o revisión: `409 operation_reused`/`operation_mismatch` |
| A01-08 | Nueva instancia de `Sheets`/`Ledger` sobre el mismo proveedor sintético: replay persistente |
| A01-09 | Dos solicitudes concurrentes con el mismo UUID: comportamiento del bloqueo local de una instancia, sin afirmar garantía distribuida |
| A01-10 | Timeout después de aplicar: reconciliación posterior por UUID y cero lote nuevo |
| A01-11/12 | Conflictos de revisión y estado: cero registro y cero lote nuevo |
| A01-13 | Pestaña ausente: lecturas disponibles y escrituras cerradas con `operations_unprepared` |
| A01-14 | Encabezado o contenido persistente alterado: rechazo cerrado |
| A01-15 | Respuesta REST de replay antiguo después de una operación posterior |

Los casos 1 y 2 deben comprobar además el número de lotes y el contenido de los lotes enviados al proveedor sintético. El caso 9 solo demuestra serialización dentro de una instancia. La garantía distribuida sigue pendiente como A-02.
