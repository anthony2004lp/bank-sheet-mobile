"""Dry-run and prepare the persistent operation registry tab on an authorized copy."""
import argparse
import json
from pathlib import Path

from app.config import Settings
from app.domain import Problem, digest
from app.sheets import (Google, OPERATIONS_HEADERS, a1, blocked, cells, quoted, raw,
                        typed, update)


def plan(google, settings):
    meta = google.metadata()
    sheets = meta.get("sheets", [])
    titles = {entry["properties"]["title"] for entry in sheets}
    if settings.operations_sheet_name in {
        settings.sheet_name, settings.catalog_sheet_name, settings.trash_sheet_name
    }:
        raise blocked("El nombre del registro de operaciones choca con otra hoja configurada.")
    if settings.operations_sheet_name in titles:
        raise blocked("La pestaña del registro de operaciones ya existe.")
    if settings.sheet_name not in titles:
        raise blocked("No se encontró la hoja de movimientos configurada.")
    used = {entry["properties"]["sheetId"] for entry in sheets}
    sheet_id = next(number for number in range(1000, 2147483647) if number not in used)
    headers = list(OPERATIONS_HEADERS)
    requests = [
        {"addSheet": {"properties": {
            "sheetId": sheet_id,
            "title": settings.operations_sheet_name,
            "gridProperties": {"rowCount": 1000, "columnCount": len(headers), "frozenRowCount": 1},
        }}},
        update(sheet_id, 1, 0, [typed(header) for header in headers]),
    ]
    approval = digest([
        settings.spreadsheet_id,
        settings.operations_sheet_name,
        sheet_id,
        headers,
        sorted((entry["properties"]["sheetId"], entry["properties"]["title"]) for entry in sheets),
    ])
    return approval, requests, sheet_id


def verify(google, settings, sheet_id):
    meta = google.metadata()
    sheet = next((entry for entry in meta.get("sheets", [])
                  if entry["properties"]["title"] == settings.operations_sheet_name), None)
    if sheet is None or sheet["properties"]["sheetId"] != sheet_id:
        raise blocked("No se pudo verificar la pestaña del registro de operaciones.")
    grid = sheet["properties"].get("gridProperties", {})
    if grid.get("rowCount", 0) < 1 or grid.get("columnCount", 0) < len(OPERATIONS_HEADERS):
        raise blocked("La pestaña del registro de operaciones tiene dimensiones insuficientes.")
    width = a1(len(OPERATIONS_HEADERS) - 1)
    result = google.grids([quoted(settings.operations_sheet_name) + f"A1:{width}1"])
    rows = cells(result.get(settings.operations_sheet_name, []))
    headers = [raw(rows.get(1, {}).get(index, {})) or "" for index in range(len(OPERATIONS_HEADERS))]
    if headers != list(OPERATIONS_HEADERS):
        raise blocked("Los encabezados del registro de operaciones no coinciden.")


def save_new(path, value):
    with Path(path).open("x", encoding="utf-8") as output:
        json.dump(value, output, ensure_ascii=False, indent=2)
        output.write("\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True, help="ID de la copia aislada explícitamente autorizada")
    parser.add_argument("--confirm", help="Huella del dry-run")
    parser.add_argument("--backup-confirmed", action="store_true")
    parser.add_argument("--out", help="Archivo nuevo para el informe")
    args = parser.parse_args()
    settings = Settings()
    if args.target != settings.spreadsheet_id:
        raise blocked("El ID explícito no coincide con la configuración.")
    writes = bool(args.confirm)
    if writes and (not settings.allow_schema_maintenance or settings.writes_enabled or
                   not args.backup_confirmed or not args.out or Path(args.out).exists()):
        raise blocked("Confirma la huella, acredita un respaldo, usa una salida nueva y habilita solo mantenimiento.")
    google = Google(settings, readonly=not writes)
    approval, requests, sheet_id = plan(google, settings)
    report = {"approval": approval, "sheet": settings.operations_sheet_name,
              "sheet_id": sheet_id, "headers": list(OPERATIONS_HEADERS)}
    if args.confirm:
        if args.confirm != approval:
            raise blocked("La huella no coincide con el plan vigente.")
        google.batch(requests)
        verify(google, settings, sheet_id)
        report["prepared"] = True
    if args.out:
        save_new(args.out, report)
    else:
        print(json.dumps(report, ensure_ascii=True, indent=2))


if __name__ == "__main__":
    try:
        main()
    except Problem as exc:
        print(json.dumps({"error": exc.code, "message": exc.message, "details": exc.details},
                         ensure_ascii=True))
        raise SystemExit(1) from None
    except OSError:
        print("No se pudo completar el procedimiento. Revisa la configuración y los archivos locales.")
        raise SystemExit(1) from None
