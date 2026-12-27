# Inspección, mapeo y migración

Haz el procedimiento primero en una copia íntegra dedicada, con fórmulas, permisos, validaciones, formatos y referencias. Establece `SPREADSHEET_ID` de la copia en el entorno privado y comparte únicamente los libros autorizados con la cuenta de servicio. Conserva otra copia o un punto de restauración independiente. Verifica que locale, zona horaria y fórmulas sean equivalentes, incluyendo conexiones o referencias externas que Google pueda tratar de manera diferente al copiar.

## Inspección

Desde `backend`, después de recibir autorización para acceder a la copia:

```powershell
python -m scripts.sheets_admin inspect --target $env:SPREADSHEET_ID --rows 1000 --columns 40 --out copia.inspect.json
```

Si el ID está en `.env`, asigna también a `$env:SPREADSHEET_ID` el mismo identificador autorizado para usar los comandos. El informe de inspección contiene títulos, identificadores numéricos de hojas, dimensiones, rangos, posibles filas de cabecera, tipos de celda, firmas de fórmulas, formatos numéricos y tipos de validación. Puedes aumentar la muestra dentro del límite de seguridad. La selección de encabezados y la revisión de fórmulas, filas de totales, referencias directas e indirectas, saldos iniciales, rangos que se expanden y protecciones requieren abrir la copia. El informe evita publicar los valores de las celdas de muestra y las fórmulas completas.

Con el entorno virtual activo, `draft` puede generar el mapa inicial desde la fila revisada. Indica el ancho, el intervalo y las equivalencias por encabezado. El siguiente ejemplo usa exclusivamente el libro sintético.

```powershell
python -m scripts.sheets_admin draft --target $env:SPREADSHEET_ID --header-row 1 --first-row 3 --last-row 25 --columns 8 --date-storage iso --field 'fecha=Fecha' --field 'tipo=Clase' --field 'categoria=Rubro' --field 'monto=Importe' --field 'descripcion=Concepto' --out copia.local.json
```

Usa `backend/mapping.example.json` como ejemplo sintético. Construye `mapping.local.json` con encabezados exactos desde A hasta el final de la tabla (usa `""` para huecos). Las filas de cabecera, plantilla y región aprobada son inclusivas y empiezan en 1. Las posiciones de columnas del catálogo empiezan en 0 desde A, aunque el rango de catálogo comience en otra columna. Selecciona almacenamiento de fecha ISO o serial e importe numérico o texto de acuerdo al libro. En `boundary_rows` enumera las filas fijas de control, por ejemplo totales. En `formula_columns` enumera únicamente fórmulas de fila cuya propagación desde `template_row` se comprobó. Una plantilla permanece fuera de la región contable. Las fórmulas matriciales y las referencias fijas requieren una revisión específica. La huella detecta cambios de estructura registrada y tamaño de la rejilla. El alta manual debe mantenerse dentro de la región autorizada. Si se requiere ampliar la región, revisa rangos y referencias y vuelve a sellar de manera explícita.

Reserva filas vacías con los formatos y validaciones aprobados y cuatro columnas adyacentes libres. Las filas de la papelera retienen su posición de origen. Una fila archivada no puede reutilizarse para altas de la app. Si alguien ocupa ese espacio desde Sheets, la restauración se detiene y solicita intervención. Si una fórmula o referencia hace inseguro vaciar la fila, conserva `trash_approved` en `false`. Una estrategia lógica necesitaría revisión y cambios específicos de las fórmulas del libro.

## Preparación y control

1. Configura el mapeo provisional y ejecuta `review` para identificar inválidos, duplicados y filas sin UUID. Usa `plan` para obtener recuentos y la huella de aprobación. Incluye `--with-trash` solo con estrategia aprobada.
2. Después de la autorización de migración y de constatar el backup, habilita `ALLOW_SCHEMA_MAINTENANCE` y conserva `WRITES_ENABLED=false`. Evita cambios humanos y otros procesos durante el procedimiento.
3. Aplica la misma propuesta con la huella que entrega `plan`. El comando prepara columnas, UUID y papelera en lote, y emite un archivo nuevo de mapeo provisional. Si la respuesta fuese ambigua, inspecciona el libro y reconstruye un plan vigente antes de volver a aplicar. Evita repetir el comando con la versión antigua del mapa.
4. Configura `SHEET_MAPPING_PATH` con el mapa propuesto y revisa filas, fórmulas, formatos, referencias, categorías, permisos y conciliación después de la migración. Agrega la aprobación de papelera al mapa solo cuando corresponda. Ejecuta `review` y `seal` con la huella obtenida para guardar el mapeo definitivo. La huella liga el mapeo al ID de libro.
5. Conserva mantenimiento apagado salvo durante normalización autorizada. Activa escrituras exclusivamente en el destino aprobado y con un trabajador.

```powershell
python -m scripts.sheets_admin review --target $env:SPREADSHEET_ID
python -m scripts.sheets_admin plan --target $env:SPREADSHEET_ID --with-trash
python -m scripts.sheets_admin apply --target $env:SPREADSHEET_ID --with-trash --confirm <HUELLA_DEL_PLAN> --backup-confirmed --out copia.preparada.local.json
$env:SHEET_MAPPING_PATH = 'copia.preparada.local.json'
python -m scripts.sheets_admin review --target $env:SPREADSHEET_ID
python -m scripts.sheets_admin seal --target $env:SPREADSHEET_ID --confirm <HUELLA_ESTRUCTURAL> --out copia.sellada.local.json
```

Los términos entre ángulos representan valores a sustituir. La generación de informes con `--out` exige un archivo nuevo. Después de migrar, puedes proteger o rotular columnas técnicas y papelera. Si cambias protecciones en la estructura, revisa y vuelve a sellar. Para normalizar nuevas filas usa Ajustes con mantenimiento habilitado o el comando `normalize --confirm NORMALIZAR --backup-confirmed` con el ID explícito y las escrituras normales apagadas.

Si necesitas recuperar la copia, desactiva escrituras y revisa las colas de los dispositivos antes de restaurar desde el historial de versiones o desde la copia completa. Revalida huella e identidades antes de volver a sincronizar.

## Desactivación en la misma fila

El libro de ocho hojas con encabezado de movimientos en la fila 4 dispone de un procedimiento específico, `python -m scripts.prepare_logical_copy`. El dry-run contrasta encabezados, capacidad, fórmulas y dependencias directas de gráficos. Después de revisar el resultado, `--confirm`, `--backup` y `--out` permiten aplicar el plan vigente con mantenimiento habilitado y escrituras normales deshabilitadas. Conserva el respaldo de las celdas afectadas en una ruta privada.

La preparación añade metadatos en L:Q y adapta el impacto, las sumas y los conteos existentes para que `INACTIVO` quede excluido. El mapeo liga las fórmulas revisadas al libro preparado. Los registros manuales con estado vacío siguen activos. Se conservan los periodos existentes, incluidos los registros con mes pero sin día. Al cambiar a otro libro, prepara y concilia el destino por separado antes de habilitar escrituras. La huella del mapa de esta copia no es transferible al original.

## Registro persistente de operaciones

Las escrituras requieren una pestaña técnica adicional, `BSM_Operaciones` por defecto (`OPERATIONS_SHEET_NAME`), para que la idempotencia sobreviva a reinicios y despliegues de Render sin usar almacenamiento efímero. La pestaña es de solo uso del backend: no debe editarse a mano ni reutilizarse como papelera. Cada fila registra una operación aplicada con estas columnas en la fila 1, en este orden exacto:

| Columna | Contenido |
|---|---|
| `BSM_OPERATION_ID` | UUID v4 de la operación recibida en `operation_id` o `Idempotency-Key` |
| `BSM_ENTITY_ID` | UUID v4 del movimiento afectado |
| `BSM_ACTION` | `CREATE`, `UPDATE`, `DELETE` o `RESTORE` |
| `BSM_REQUEST_HASH` | SHA-256 de la acción, movimiento, revisión esperada y cambios solicitados |
| `BSM_EXPECTED_REVISION` | Revisión esperada o vacía en `CREATE` |
| `BSM_RESULT_REVISION` | Revisión del movimiento resultante |
| `BSM_RESULT_STATE` | `activo` o `papelera` |
| `BSM_RESULT_JSON` | Movimiento resultante serializado en JSON compacto |
| `BSM_RECORDED_AT` | Marca UTC con zona horaria |

El backend añade la fila del registro en el mismo `batchUpdate` atómico que modifica el movimiento, y valida encabezados y filas al leer. Una repetición legítima devuelve el resultado guardado con `replay: true` y no escribe. Un UUID reutilizado con otro movimiento o contenido responde conflicto. Si la pestaña falta, las lecturas siguen funcionando y las escrituras fallan cerradas con `operations_unprepared`.

La atomicidad del lote no sustituye una exclusión mutua distribuida. El bloqueo `RLock` serializa solicitudes dentro del mismo proceso; dos instancias simultáneamente activas pueden leer el mismo estado y competir. No se afirma deduplicación global distribuida. Hasta resolver A-02, despliega un único proceso/worker sobre el mismo libro y evita escribir desde dos servicios simultáneos.

Prepara esta pestaña únicamente en una copia aislada autorizada, nunca en el libro real desde este procedimiento. Requiere `ALLOW_SCHEMA_MAINTENANCE=true`, `WRITES_ENABLED=false`, una versión histórica o copia de respaldo confirmada y un archivo de salida nuevo. Ejecuta primero la preparación de la copia y luego:

```powershell
python -m scripts.prepare_operations_log --target $env.SPREADSHEET_ID
# Revisa el informe y confirma la huella con mantenimiento habilitado y escrituras apagadas:
python -m scripts.prepare_operations_log --target $env.SPREADSHEET_ID --confirm <HUELLA_DRY_RUN> --backup-confirmed --out operaciones.publicadas.local.json
```

El script crea la hoja (1000 filas, 9 columnas, fila 1 congelada) y escribe los encabezados en un solo lote; no modifica otras celdas. Al añadir la pestaña cambia la estructura del libro, por lo que después hay que revisar y volver a sellar el mapeo de esa copia:

```powershell
python -m scripts.sheets_admin review --target $env:SPREADSHEET_ID
python -m scripts.sheets_admin seal --target $env:SPREADSHEET_ID --confirm <HUELLA_ESTRUCTURAL_NUEVA> --out copia.con.operaciones.local.json
```

Copia el mapeo recién sellado al archivo que use el servidor de la copia y vuelve a desactivar `ALLOW_SCHEMA_MAINTENANCE`. La huella sella la pestaña y sus protecciones; si se elimina, renombra o cambia su encabezado, el servidor falla cerrado. Si la pestaña agota su capacidad de filas, amplía la hoja desde Sheets sin cambiar encabezados y sin borrar filas históricas.
