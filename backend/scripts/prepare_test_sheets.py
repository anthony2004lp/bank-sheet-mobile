"""Safely prepare isolated test tabs in the configured spreadsheet."""
import argparse
import json
from pathlib import Path

from app.config import Settings
from app.domain import Problem, digest
from app.sheets import (Google, Mapping, OPERATIONS_HEADERS, Sheets, WRITABLE_CELL, a1,
                        blocked, cells, quoted, raw, update)

TEST_MOVEMENTS = "BSM_Pruebas"
TEST_OPERATIONS = "BSM_Operaciones_Pruebas"
SOURCE_MOVEMENTS = "Movimientos"


def source_template(google, mapping):
    end = a1(len(mapping.headers) - 1)
    ranges = [
        f"{quoted(SOURCE_MOVEMENTS)}A{mapping.header_row}:{end}{mapping.header_row}",
        f"{quoted(SOURCE_MOVEMENTS)}A{mapping.template_row}:{end}{mapping.template_row}",
    ]
    grid = cells(google.grids(ranges)[SOURCE_MOVEMENTS])
    headers = [raw(grid.get(mapping.header_row, {}).get(col, {})) or ""
               for col in range(len(mapping.headers))]
    if headers != mapping.headers:
        raise blocked("Los encabezados de Movimientos no coinciden con el mapeo vigente.")
    template = grid.get(mapping.template_row, {})
    formulas = {}
    for name in mapping.formula_columns:
        col = mapping.headers.index(name)
        entered = template.get(col, {}).get("userEnteredValue", {})
        if "formulaValue" not in entered:
            raise blocked("La plantilla aprobada no contiene todas las fórmulas.")
        formulas[name] = {
            key: value for key, value in template[col].items() if key in WRITABLE_CELL
        }
    return grid.get(mapping.header_row, {}), formulas


def plan(google, settings, mapping):
    if settings.bsm_mode != "test":
        raise blocked("Este procedimiento requiere BSM_MODE=test.")
    if (settings.sheet_name != TEST_MOVEMENTS or
            settings.operations_sheet_name != TEST_OPERATIONS):
        raise blocked("Los nombres de destino no corresponden al modo test.")
    meta = google.metadata()
    sheets = meta.get("sheets", [])
    titles = {entry["properties"]["title"] for entry in sheets}
    if TEST_MOVEMENTS in titles or TEST_OPERATIONS in titles:
        raise blocked("Una pestaña de prueba ya existe; no se sobrescribirá.")
    if SOURCE_MOVEMENTS not in titles:
        raise blocked("No se encontró la hoja de producción Movimientos.")
    used = {entry["properties"]["sheetId"] for entry in sheets}
    movement_id = next(number for number in range(1000, 2147483647) if number not in used)
    used.add(movement_id)
    operations_id = next(number for number in range(1000, 2147483647) if number not in used)
    header_cells, formulas = source_template(google, mapping)
    movement_width = max(len(mapping.headers), 26)
    requests = [
        {"addSheet": {"properties": {
            "sheetId": movement_id,
            "title": TEST_MOVEMENTS,
            "gridProperties": {"rowCount": 1000, "columnCount": movement_width},
        }}},
        {"addSheet": {"properties": {
            "sheetId": operations_id,
            "title": TEST_OPERATIONS,
            "gridProperties": {
                "rowCount": 1000,
                "columnCount": len(OPERATIONS_HEADERS),
                "frozenRowCount": 1,
            },
        }}},
        update(movement_id, mapping.header_row, 0,
               [{key: value for key, value in header_cells.get(col, {}).items()
                 if key in WRITABLE_CELL}
                for col in range(len(mapping.headers))],
               ",".join(WRITABLE_CELL)),
    ]
    for name, cell_value in formulas.items():
        requests.append(update(
            movement_id,
            mapping.template_row,
            mapping.headers.index(name),
            [cell_value],
            ",".join(WRITABLE_CELL),
        ))
    requests.append(update(
        operations_id,
        1,
        0,
        [{"userEnteredValue": {"stringValue": header}} for header in OPERATIONS_HEADERS],
    ))
    approval = digest([
        settings.spreadsheet_id,
        settings.bsm_mode,
        TEST_MOVEMENTS,
        TEST_OPERATIONS,
        movement_id,
        operations_id,
        mapping.headers,
        formulas,
        sorted((entry["properties"]["sheetId"], entry["properties"]["title"])
               for entry in sheets),
    ])
    return approval, requests, movement_id, operations_id, formulas


def verify(google, settings, mapping, movement_id, operations_id, formulas):
    meta = google.metadata()
    sheets = {entry["properties"]["title"]: entry["properties"] for entry in meta["sheets"]}
    if (sheets.get(TEST_MOVEMENTS, {}).get("sheetId") != movement_id or
            sheets.get(TEST_OPERATIONS, {}).get("sheetId") != operations_id):
        raise blocked("No se pudieron verificar las pestañas de prueba.")
    ranges = [
        f"{quoted(TEST_MOVEMENTS)}A{mapping.header_row}:{a1(len(mapping.headers) - 1)}"
        f"{mapping.header_row}",
        f"{quoted(TEST_MOVEMENTS)}A{mapping.template_row}:{a1(len(mapping.headers) - 1)}"
        f"{mapping.template_row}",
        f"{quoted(TEST_OPERATIONS)}A1:{a1(len(OPERATIONS_HEADERS) - 1)}1",
    ]
    result = google.grids(ranges)
    movement = cells(result[TEST_MOVEMENTS])
    headers = [raw(movement.get(mapping.header_row, {}).get(col, {})) or ""
               for col in range(len(mapping.headers))]
    if headers != mapping.headers:
        raise blocked("Los encabezados de la hoja de prueba no coinciden.")
    template = movement.get(mapping.template_row, {})
    for name, expected in formulas.items():
        actual = template.get(mapping.headers.index(name), {}).get("userEnteredValue", {})
        if actual != expected.get("userEnteredValue", {}):
            raise blocked("Una fórmula de la hoja de prueba no coincide.")
    operations = cells(result[TEST_OPERATIONS])
    operation_headers = [
        raw(operations.get(1, {}).get(col, {})) or ""
        for col in range(len(OPERATIONS_HEADERS))
    ]
    if operation_headers != list(OPERATIONS_HEADERS):
        raise blocked("Los encabezados del registro de prueba no coinciden.")


def save_new(path, value):
    with Path(path).open("x", encoding="utf-8") as output:
        json.dump(value, output, ensure_ascii=False, indent=2)
        output.write("\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True, help="ID exacto del libro autorizado")
    parser.add_argument("--confirm", help="Huella del dry-run")
    parser.add_argument("--backup-confirmed", action="store_true")
    parser.add_argument("--out", help="Archivo nuevo para el mapeo de prueba")
    args = parser.parse_args()
    settings = Settings()
    if args.target != settings.spreadsheet_id:
        raise blocked("El ID explícito no coincide con la configuración.")
    if settings.writes_enabled:
        raise blocked("Deshabilita WRITES_ENABLED durante la preparación.")
    if not settings.allow_schema_maintenance:
        raise blocked("Habilita solo mantenimiento autorizado para preparar las pestañas.")
    mapping = Mapping.model_validate_json(
        Path(settings.sheet_mapping_path).read_text(encoding="utf-8-sig"))
    google = Google(settings, readonly=not bool(args.confirm))
    approval, requests, movement_id, operations_id, formulas = plan(
        google, settings, mapping)
    report = {
        "approval": approval,
        "spreadsheet_id": settings.spreadsheet_id,
        "bsm_mode": settings.bsm_mode,
        "movement_sheet": TEST_MOVEMENTS,
        "movement_sheet_id": movement_id,
        "operations_sheet": TEST_OPERATIONS,
        "operations_sheet_id": operations_id,
        "headers": mapping.headers,
        "operations_headers": list(OPERATIONS_HEADERS),
    }
    if args.confirm:
        if (args.confirm != approval or not args.backup_confirmed or
                not args.out or Path(args.out).exists()):
            raise blocked("Confirma la huella, acredita revisión y usa una salida nueva.")
        google.batch(requests)
        verify(google, settings, mapping, movement_id, operations_id, formulas)
        test_mapping = Mapping.model_validate(
            mapping.model_dump() | {"sheet_id": movement_id, "fingerprint": None})
        prepared = Sheets(settings, google=google, mapping=test_mapping).read(verify=False)
        test_mapping.fingerprint = prepared.fingerprint
        save_new(args.out, test_mapping.model_dump())
        report["prepared"] = True
    if args.out and not args.confirm:
        save_new(args.out, report)
    else:
        print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    try:
        main()
    except Problem as exc:
        print(json.dumps({"error": exc.code, "message": exc.message, "details": exc.details},
                         ensure_ascii=False))
        raise SystemExit(1) from None
    except (OSError, ValueError):
        print(json.dumps({"error": "preparation_failed",
                          "message": "No se pudo completar la preparación segura."},
                         ensure_ascii=False))
        raise SystemExit(1) from None
