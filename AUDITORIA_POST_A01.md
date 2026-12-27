# Auditoría posterior de A-01

Fecha: 27 de diciembre de 2026

## 1. Defectos encontrados

### D-01: operación antigua pendiente sin registro puede reejecutarse

El backend solo reconoce una operación antigua si `BSM_LAST_OP` de la fila todavía empieza por ese `operation_id`, o si existe el registro persistido. Cuando una operación posterior ya dejó `BSM_LAST_OP` con otro UUID y la operación antigua no existe en `BSM_Operaciones`, el backend no puede saber que la operación antigua fue aplicada antes.

La prueba `test_old_pending_operation_without_log_is_reexecuted` demuestra la secuencia:

1. Se aplica `DELETE old_pending`.
2. Se elimina su fila de `BSM_Operaciones` para simular una operación anterior a la introducción del ledger.
3. Se aplica `RESTORE op2`, dejando `BSM_LAST_OP=op2`.
4. Se reenvía `DELETE old_pending`.

El resultado actual es `replay=false`, se genera un tercer lote y el movimiento vuelve a `papelera`. Esto rompe la compatibilidad de una cola SQLite de Flutter que conserva una operación antigua pendiente.

La causa está en `Ledger.apply`: el registro persistido se busca primero, pero si falta, el único reconocimiento histórico es el `BSM_LAST_OP` actual. El registro no contiene una historia de operaciones anteriores.

### D-02: acción/estado incoherentes se aceptan como registro válido

`parse_operations` valida la acción dentro de `CREATE/UPDATE/DELETE/RESTORE`, valida el estado dentro de `activo/papelera`, pero no exige la relación entre ambos:

- `CREATE`/`UPDATE`/`RESTORE` -> `activo`
- `DELETE` -> `papelera`

La prueba `test_inconsistent_action_state_is_accepted_by_current_parser` modifica una fila de `DELETE` a estado `activo` y conserva el JSON resultante también con estado `activo`. El backend acepta el registro y responde replay de una operación `DELETE` con movimiento `activo`, aunque el movimiento actual está en `papelera`.

Esto permite que una fila corrupta produzca un replay incoherente. El backend debe fallar cerrado ante esa inconsistencia.

### D-03: A-02 sigue abierto entre instancias

Dos procesos independientes pueden leer el mismo estado, alcanzar el mismo lote y aplicar la operación. La prueba `test_independent_processes_both_reach_same_operation_batch` usa dos procesos reales con un proveedor compartido y una barrera. Los dos procesos llegan al `batchUpdate`; el proveedor registra dos lotes y dos filas de operación con el mismo UUID. Ambos resultados terminan en `uncertain`.

`RLock` solo serializa dentro de un proceso. `batchUpdate` solo aporta atomicidad intra-request. No existe exclusión mutua distribuida.

## 2. Garantías verificadas

Las siguientes garantías se verificaron contra código y aserciones:

- El registro se lee desde `BSM_Operaciones` antes de escribir.
- Una operación registrada con entidad, acción, hash y revisión esperada coincidentes devuelve el resultado persistido con `replay=true`.
- `DELETE op1 -> RESTORE op2 -> DELETE op1` registrado devuelve el resultado original y no genera lote nuevo.
- `RESTORE op1 -> DELETE op2 -> RESTORE op1` registrado devuelve el resultado original y no genera lote nuevo.
- Las pruebas principales verifican el número de lotes y el estado posterior.
- El reinicio simulado crea una nueva instancia de `Sheets`/`Ledger` y vuelve a leer el registro persistente.
- Un timeout después de aplicar el batch permite reconciliar con `reconcile=true` sin nuevo lote.
- El UUID reutilizado con otro movimiento devuelve `operation_reused`.
- El UUID reutilizado con acción/revisión/contenido distinto devuelve `operation_mismatch`.
- La pestaña ausente mantiene lecturas y bloquea escrituras con `operations_unprepared`.
- Un encabezado alterado falla cerrado.
- Un resultado JSON alterado falla cerrado.
- Una fila duplicada con el mismo UUID falla cerrado.
- Un hash corrupto con formato válido devuelve `operation_mismatch`.
- La huella estructural incluye la pestaña preparada por su ID/título.
- `BSM_LAST_OP` permanece como compatibilidad.
- `prepare_operations_log` exige `--target` coincidente, huella confirmada, respaldo acreditado, archivo nuevo y mantenimiento habilitado con escrituras normales apagadas.
- `sheets_admin review/seal` no escribe Google Sheets; `seal` genera el mapa local. `apply` exige mantenimiento habilitado, escrituras normales apagadas y respaldo.

## 3. Garantías no verificadas

- No se verificó deduplicación distribuida global entre instancias independientes.
- No se verificó crecimiento real de `BSM_Operaciones` cuando la cuadrícula alcanza el límite configurado.
- No se verificó una corrección distribuida externa de A-02.
- No se verificó una transición automática de operaciones antiguas pendientes.
- No se ejecutaron pruebas contra Google Sheets real.
- No se ejecutaron pruebas Flutter porque no se modificó móvil.

## 4. Compatibilidad con operaciones pendientes antiguas

La compatibilidad no es segura.

Flutter conserva el UUID existente y vuelve a enviar la operación pendiente. El backend actual recibe `op1`, lee `BSM_Operaciones` y no encuentra `op1`; luego observa que `BSM_LAST_OP` contiene `op2`; como no coincide con `op1`, continúa hacia la validación normal de revisión/estado y puede ejecutar `op1`.

No existe una migración segura basada solo en `BSM_LAST_OP`, porque esa columna conserva únicamente la última operación. No permite reconstruir `op1` ni distinguir:

- op1 fue aplicada y luego superada por op2;
- op1 nunca fue aplicada;
- op1 fue aplicada con respuesta perdida.

Por tanto, no se debe desplegar la transición con cola antigua pendiente sin un procedimiento explícito.

Procedimiento requerido antes de habilitar el ledger:

1. Detener escrituras nuevas.
2. Forzar la reconciliación de todas las operaciones antiguas pendientes con el backend anterior.
3. Confirmar o resolver cada operación pendiente antes de desplegar el ledger.
4. Después del despliegue, mantener una fase de transición donde las operaciones antiguas no registradas se pongan en cuarentena/manual.
5. No regenerar ni eliminar UUID pendientes.

Una solución automática segura requiere información adicional que hoy no existe: una marca de versión del protocolo, una cola de transición o un registro histórico reconstruible. No se encontró una migración automática válida en el código actual.

## 5. Resultado de pruebas de concurrencia

### Mismo proceso

La prueba `test_concurrent_same_operation_is_serialized_by_process_lock` pasa:

- dos hilos llegan con el mismo UUID;
- el `RLock` global serializa el flujo;
- se genera un lote;
- una respuesta es aplicada y la otra replay.

Esto demuestra serialización dentro de una instancia/proceso.

### Dos procesos independientes

La prueba `test_independent_processes_both_reach_same_operation_batch` pasa y demuestra el riesgo:

- dos procesos separados usan el mismo proveedor sintético;
- ambos alcanzan el lote;
- se generan dos lotes;
- se añaden dos filas de operación con el mismo UUID;
- ambos resultados terminan en `uncertain`.

No se afirma garantía distribuida. El proveedor usa un bloqueo solo para aplicar de forma determinista el estado compartido; ese bloqueo no representa un mecanismo de exclusión mutua del backend.

## 6. Resultado de pruebas de reinicio

`test_restart_simulated_keeps_persistent_operation_log` pasa:

- se aplican DELETE y RESTORE;
- se crea una nueva instancia de `Sheets`;
- el DELETE antiguo devuelve replay;
- el registro sigue disponible;
- no se genera lote nuevo.

La prueba demuestra persistencia sobre el proveedor sintético compartido, no persistencia real en Google Sheets.

## 7. Cambios realizados

Se modificó únicamente [backend/tests/test_operations.py](backend/tests/test_operations.py) para añadir auditoría automatizada:

- operación antigua pendiente sin registro;
- dos procesos independientes con mismo UUID;
- fila duplicada;
- hash corrupto;
- acción/estado incoherentes.

No se modificó código de producción ni Flutter.

## 8. Pruebas ejecutadas y resultados reales

Comandos:

```powershell
cd backend
./.venv-validation/Scripts/python.exe -m pytest tests/test_operations.py -q -p no:cacheprovider --disable-warnings
./.venv-validation/Scripts/python.exe -m pytest tests -q -p no:cacheprovider --disable-warnings
```

Resultados:

- `tests/test_operations.py`: 21 aprobadas.
- Suite backend completa: 65 aprobadas.
- 11 advertencias de dependencias, sin fallos.

La suite no usa Google Sheets real.

## 9. Riesgos pendientes

### A-02: carrera entre instancias

La corrección viable es una arquitectura de un único escritor:

- mantener un único proceso/worker sobre el mismo libro, o
- introducir un lock distribuido fuerte con lease/fencing antes de leer y escribir.

Un lock distribuido debe fallar cerrado, usar un lease acotado y comprobar el token antes de aceptar el lote. No basta con un mutex local ni con `batchUpdate`.

Si se usa un almacén externo de operaciones, debe ser transaccional y no reemplazar la fuente de verdad definida por `BSM_Operaciones`. La opción más simple para la arquitectura actual es mantener un único escritor y bloquear despliegues concurrentes.

### Compatibilidad de cola antigua

La transición requiere un procedimiento operativo o una actualización de Flutter que cuarentena operaciones antiguas no registradas. No se encontró una reconciliación segura automática.

### Registro corrupto

La relación acción/estado debe validarse en `parse_operations`. Mientras no se corrija, una fila corrupta puede producir replay incoherente.

### Capacidad

El script crea 1000 filas. El código no verifica de forma explícita la capacidad restante ni el crecimiento real del rango. La documentación exige ampliación manual. No se realizó una prueba contra una hoja real agotada.

## 10. Veredicto final

# NO APROBADO: REQUIERE CORRECTIONS

La idempotencia persistente funciona para operaciones ya registradas y para reintentos posteriores, pero la transición no es segura para operaciones pendientes antiguas que faltan en `BSM_Operaciones`. Además, una fila corrupta con acción/estado incoherentes se acepta y A-02 sigue abierto entre instancias.

No se habilitaron escrituras de producción, no se desplegó en Render y no se tocó Google Sheets real.
