# Plan de pruebas sobre el mismo spreadsheet

## Objetivo

Validar el aislamiento usando el mismo `SPREADSHEET_ID` configurado, sin crear otro documento y sin escribir en hojas financieras de producción.

## Protección previa

Antes de cada prueba:

1. comprobar `SPREADSHEET_ID`;
2. comprobar `BSM_MODE=test`;
3. comprobar `SHEET_NAME=BSM_Pruebas`;
4. comprobar `OPERATIONS_SHEET_NAME=BSM_Operaciones_Pruebas`;
5. comprobar `SHEET_MAPPING_PATH=mapping.test.json`;
6. comprobar `WRITES_ENABLED=false` para preparación;
7. comprobar `ALLOW_SCHEMA_MAINTENANCE=false` para integración;
8. abortar ante cualquier discrepancia.

## Pruebas automatizadas

Comandos ejecutados:

```powershell
cd backend
py -3.12 -m pytest -q
```

```powershell
cd mobile
flutter test
```

Cobertura:

- selección y rechazo de destinos;
- separación de registros;
- separación de `book_scope`;
- idempotencia y reutilización de UUID;
- revisiones;
- altas, ediciones, bajas y restauraciones;
- conflictos;
- operaciones pendientes;
- migraciones SQLite;
- cambio de entorno;
- compatibilidad anterior.

## Preparación de pestañas

Dry-run:

```powershell
$env:BSM_MODE='test'
$env:SHEET_NAME=' '
$env:OPERATIONS_SHEET_NAME=' '
$env:ALLOW_SCHEMA_MAINTENANCE='true'
$env:WRITES_ENABLED='false'
py -3.12 -m scripts.prepare_test_sheets --target <SPREADSHEET_ID>
```

La confirmación exige:

- huella exacta del dry-run;
- `--backup-confirmed`;
- archivo de salida nuevo;
- mantenimiento local;
- escrituras normales deshabilitadas.

## Integración real

Comando:

```powershell
$env:BSM_MODE='test'
$env:SHEET_NAME=' '
$env:OPERATIONS_SHEET_NAME=' '
$env:SHEET_MAPPING_PATH='mapping.test.json'
$env:WRITES_ENABLED='true'
$env:ALLOW_SCHEMA_MAINTENANCE='false'
py -3.12 -m scripts.integration_test_test_mode
```

El script:

1. verifica el ID y el modo;
2. verifica las pestañas de prueba;
3. obtiene la categoría válida;
4. inserta `BSM_TEST_<UUID>`;
5. consulta desde el backend;
6. edita el importe;
7. consulta el cambio;
8. elimina lógicamente;
9. verifica la papelera;
10. restaura;
11. repite el mismo UUID/payload;
12. rechaza el mismo UUID con payload distinto;
13. limpia solo el movimiento sintético;
14. verifica que `Movimientos` no contiene el marcador;
15. verifica que `BSM_Operaciones` no aparece.

## Criterios de aprobación

- respuestas HTTP esperadas;
- libro y modo confirmados por `/status`;
- operaciones en el registro de prueba;
- ningún registro sintético en `Movimientos`;
- ningún cambio en `BSM_Operaciones`;
- limpieza exclusiva del UUID creado.

## Resultado actual

El plan se ejecutó con el documento configurado. La integración real fue aprobada y la limpieza quedó en estado `papelera`.
