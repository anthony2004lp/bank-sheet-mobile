# Resultados de pruebas BSM

## Estado de finalización

- Implementación completada: sí.
- Pruebas automatizadas aprobadas: sí.
- Integración real con Google Sheets aprobada: sí.
- Pruebas bloqueadas por configuración/permisos: no.

## Configuración utilizada

- Documento: `1sRPNzC4PF-Ll7cXhSbwAfSi9FPEMGFBYFRSlLmFhFrg`.
- Modo: `test`.
- Movimientos: `BSM_Pruebas`, hoja `1000`.
- Operaciones: `BSM_Operaciones_Pruebas`, hoja `1001`.
- Mapeo: `backend/mapping.test.json`.
- Credenciales locales: disponibles.
- `WRITES_ENABLED`: habilitado solo en el proceso local de integración.
- `ALLOW_SCHEMA_MAINTENANCE`: deshabilitado durante integración.

## Pruebas automatizadas

### Backend

Comando:

```powershell
cd backend
py -3.12 -m pytest -q
```

Resultado:

- `73 passed`;
- `0 failed`;
- 11 warnings de deprecación externos a la implementación.

Se verificaron selección de entorno, rechazo cruzado, separación de registros, alcance, idempotencia, revisiones, altas, ediciones, bajas, restauraciones, conflictos, operaciones pendientes y compatibilidad.

### Flutter

Comando:

```powershell
cd mobile
flutter test
```

Resultado:

- todas las pruebas aprobadas;
- `0 failed`;
- incluye migración SQLite v4, outbox, cambio de alcance y protección ante cambio de entorno.

## Integración real con Google Sheets

El script `backend/scripts/integration_test_test_mode.py` ejecutó el ciclo real:

1. alta sintética `BSM_TEST_f4b40611-bdbd-4cf9-ba9e-42490200d181`;
2. lectura desde backend;
3. edición de `12.34` a `23.45`;
4. lectura del cambio;
5. baja lógica;
6. comprobación de estado en papelera;
7. restauración;
8. repetición del mismo UUID/payload con replay;
9. rechazo del mismo UUID con payload distinto;
10. limpieza lógica del movimiento sintético;
11. comprobación de producción limpia.

UUIDs sintéticos:

- movimiento: `f4b40611-bdbd-4cf9-ba9e-42490200d181`;
- creación: `cec1dc1b-e805-41a5-89b9-1140264ef63b`;
- edición: `9021d245-c38f-48bd-b2dd-1439e1cb3b99`;
- baja: `1e4f520a-c21b-4290-adb5-6a1c321c6882`;
- restauración: `6d04a087-94f8-405d-8696-0dbf514f234e`;
- limpieza: `413f164c-d7b8-4bf9-8fc5-928169579958`.

Resultado del script:

- `created=true`;
- `edited=true`;
- `deleted=true`;
- `restored=true`;
- `idempotent_replay=true`;
- `different_payload_rejected=true`;
- `production_movement_clean=true`;
- `production_operations_unchanged=true`;
- `cleanup_state=papelera`.

## Protección de producción

Se verificó:

- `Movimientos` conserva el ID `1297160501`;
- `Movimientos` no contiene el marcador `BSM_TEST_`;
- `BSM_Operaciones` no fue creada ni modificada;
- `BSM_Operaciones` no aparece en los metadatos finales;
- las hojas de producción conservan sus IDs anteriores;
- no hubo despliegue ni cambio en Render.

Las operaciones de prueba quedaron en `BSM_Operaciones_Pruebas`. El movimiento sintético fue limpiado mediante baja lógica y quedó en la papelera de prueba.

## Archivos modificados

Código:

- `backend/app/config.py`
- `backend/app/main.py`
- `backend/app/api_models.py`
- `backend/.env.example`
- `backend/tests/test_config.py`
- `backend/tests/conftest.py`
- `backend/tests/test_operations.py`
- `backend/scripts/prepare_test_sheets.py`
- `backend/scripts/integration_test_test_mode.py`
- `backend/mapping.test.json`

Documentación:

- `AUDITORIA_AISLAMIENTO_BSM.md`
- `PLAN_PRUEBAS_MISMO_SPREADSHEET.md`
- `GUIA_CARGA_MOVIMIENTOS_LOCALES.md`
- `RESULTADOS_PRUEBAS_BSM.md`
- `docs/MANUAL_CONFIGURACION.md`
- `docs/CONTRATO_API.md`
- `docs/SINCRONIZACION.md`
- `docs/ARQUITECTURA.md`

No se modificaron archivos Flutter, porque la protección existente de outbox y `book_scope` ya era suficiente y el alcance nuevo se recibe desde el backend.

## Riesgos pendientes

- `mapping.test.json` está asociado a la hoja de prueba `1000`; recrearla exige regenerar el mapeo.
- La hoja de prueba conserva registros sintéticos de la integración.
- El registro de prueba conserva operaciones sintéticas. No se usa limpieza general.
- La carga de datos reales locales aún no se realizó.
- La configuración de Render no fue modificada; se debe conservar `WRITES_ENABLED=false` y `ALLOW_SCHEMA_MAINTENANCE=false`.

## Bloqueos manuales

Ninguno. Las credenciales locales estaban disponibles y la cuenta de servicio pudo leer y escribir exclusivamente en las pestañas de prueba.
