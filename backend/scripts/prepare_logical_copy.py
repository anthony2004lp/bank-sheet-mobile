"""Dry-run and prepare the reviewed eight-tab layout for in-row deactivation."""
import argparse
import json
import math
import re
from dataclasses import asdict, dataclass
from pathlib import Path
from uuid import uuid4

from app.config import Settings
from app.domain import ACTIVE_LABEL, LOGICAL_TECH, TECH, Problem, digest
from app.sheets import Google, Mapping, Sheets, blocked, cells, formula_checksum, quoted, raw, typed, update

HEADERS = ["ID", "Fecha", "Periodo", "Tipo", "Categoría", "Descripción", "Monto (S/)",
           "Impacto Neto (S/)", "Saldo Acum. (S/)", "Persona / Entidad", "Observaciones"]
TABS = {"Dashboard", "Resumen_Mensual", "Movimientos", "Pasajes_Mama", "Fondo_Mamita",
        "Deudas_Pendientes", "Notas_Referencia", "Catalogos"}
AGGREGATES = {"Dashboard", "Resumen_Mensual"}
REGION = "A1:Z1000"
TOP = re.compile(r"^=(SUMIFS|COUNTIFS|COUNTA)\(", re.IGNORECASE)
FIRST_RANGE = re.compile(
    r"^\s*(?:'Movimientos'!|Movimientos!)?\$?([A-Z]+)\$?(\d+):\$?([A-Z]+)\$?(\d+)\s*(?=[,)])",
    re.IGNORECASE,
)


def add_status(formula, source=""):
    root = TOP.match(formula)
    span = FIRST_RANGE.match(formula[root.end():]) if root else None
    if not span or span[1].upper() != span[3].upper():
        raise blocked("Hay una fórmula de agregación que requiere revisión manual.")
    depth, in_string = 1, False
    for end in range(root.end(), len(formula)):
        char = formula[end]
        if char == '"':
            in_string = not in_string
        elif not in_string:
            depth += (char == "(") - (char == ")")
            if depth == 0:
                break
    else:
        raise blocked("La fórmula no tiene cierre.")
    arguments = formula[root.end():end]
    criterion_range = f"{source}$P${span[2]}:$P${span[4]}"
    condition = f',{criterion_range},"<>INACTIVO"'
    if root[1].upper() == "COUNTA":
        if arguments.strip() != span[0].strip():
            raise blocked("COUNTA contiene argumentos adicionales.")
        return f'=COUNTIFS({arguments},"<>"{condition})' + formula[end + 1:]
    return formula[:end] + condition + formula[end:]


def chart_sources(value):
    if isinstance(value, dict):
        if "sourceRange" in value:
            yield from value["sourceRange"].get("sources", [])
        for child in value.values():
            yield from chart_sources(child)
    elif isinstance(value, list):
        for child in value:
            yield from chart_sources(child)


@dataclass
class Change:
    title: str
    sheet_id: int
    row: int
    col: int
    old: dict
    new: dict
    formula: bool = False

    def request(self, reverse=False):
        return update(self.sheet_id, self.row, self.col, [self.old if reverse else self.new])


def prepare(google, settings):
    if settings.sheet_name != "Movimientos" or settings.catalog_sheet_name != "Catalogos":
        raise blocked("Este procedimiento requiere los nombres revisados de las hojas.")
    response = google.execute(google.api.get(spreadsheetId=settings.spreadsheet_id,
                                             fields="sheets(properties(title,sheetId,gridProperties),charts(spec))"))
    props = {entry["properties"]["title"]: entry["properties"] for entry in response["sheets"]}
    if set(props) != TABS or any((p["gridProperties"]["rowCount"], p["gridProperties"]["columnCount"]) != (1000, 26)
                                 for p in props.values()):
        raise blocked("La estructura difiere del libro de ocho hojas revisado.")
    ids = {name: p["sheetId"] for name, p in props.items()}
    if any(r.get("sheetId") == ids["Movimientos"] for entry in response["sheets"]
           for chart in entry.get("charts", []) for r in chart_sources(chart)):
        raise blocked("Hay un gráfico conectado directamente a Movimientos que requiere revisión.")
    before = all_grids(google)
    movement_rows = cells(before["Movimientos"])
    if [raw(movement_rows[4].get(col, {})) for col in range(len(HEADERS))] != HEADERS:
        raise blocked("Los encabezados de movimientos difieren del diseño revisado.")
    if any(c.get("userEnteredValue") or c.get("note") or c.get("dataValidation")
           for row in movement_rows.values() for col, c in row.items() if 11 <= col <= 16):
        raise blocked("Las columnas previstas para metadatos ya están en uso.")
    if any(row >= 600 and any(cols.get(col, {}).get("userEnteredValue") for col in range(1, 7))
           for row, cols in movement_rows.items()):
        raise blocked("Hay movimientos fuera de la región revisada.")
    base = Mapping(sheet_id=ids["Movimientos"], header_row=4, first_row=5, last_row=599,
                   headers=HEADERS, fields={"fecha": "Fecha", "tipo": "Tipo", "categoria": "Categoría",
                                            "descripcion": "Descripción", "monto": "Monto (S/)"},
                   date_storage="serial", type_labels={"Entrada": "Ingreso", "Salida": "Salida"},
                   type_aliases={"Sueldo": "Entrada"}, period_column="Periodo", template_row=600,
                   formula_columns=[HEADERS[i] for i in (0, 7, 8)],
                   catalog={"range": "C5:C20", "category_column": 2})
    state = Sheets(settings, google=google, mapping=base).read(verify=False)
    if not state.active or not state.empty:
        raise blocked("Se requieren movimientos y filas disponibles para preparar la copia.")
    changes, touched_aggregates = [], set()
    for title, block in before.items():
        for row, columns in cells(block).items():
            for col, cell in columns.items():
                entered = cell.get("userEnteredValue", {})
                old = entered.get("formulaValue")
                if not old:
                    continue
                if title == "Movimientos" and col == 7 and 5 <= row <= 600:
                    if not old.startswith("=IF(") or not re.search(rf"\bG{row}\b", old):
                        raise blocked("Una fórmula de impacto difiere de la revisada.", {"row": row})
                    new = f'=IF($P{row}="INACTIVO",0,{old[1:]})'
                elif title == "Movimientos" and row == 3 and TOP.match(old):
                    new = add_status(old)
                elif title != "Movimientos" and re.search(r"(?:'Movimientos'|Movimientos)!", old, re.I):
                    if title not in AGGREGATES:
                        raise blocked("Una hoja auxiliar referencia Movimientos.", {"sheet": title})
                    new = add_status(old, "Movimientos!")
                    touched_aggregates.add(title)
                else:
                    continue
                changes.append(Change(title, ids[title], row, col, {"userEnteredValue": entered},
                                      {"userEnteredValue": {"formulaValue": new}}, True))
    impacts = sum(c.title == "Movimientos" and c.col == 7 and c.row >= 5 for c in changes)
    if touched_aggregates != AGGREGATES or impacts != 596:
        raise blocked("Las fórmulas de impacto o de resumen difieren del diseño revisado.",
                      {"impact_rows": impacts, "summary_sheets": sorted(touched_aggregates)})
    for col, label in enumerate(TECH + LOGICAL_TECH, 11):
        changes.append(Change("Movimientos", ids["Movimientos"], 4, col, {}, typed(label)))
    for row in state.active:
        changes.extend([
            Change("Movimientos", ids["Movimientos"], row.number, 11, {}, typed("planned-uuid")),
            Change("Movimientos", ids["Movimientos"], row.number, 15, {}, typed(ACTIVE_LABEL)),
        ])
    approval = digest([settings.spreadsheet_id, base.model_dump(), [asdict(change) for change in changes],
                       [[row.number, row.item] for row in state.active]])
    return base, state, before, changes, approval


def all_grids(google):
    return google.grids([quoted(title) + REGION for title in sorted(TABS)])


def write_private(path, content):
    with Path(path).open("x", encoding="utf-8") as file:
        json.dump(content, file, ensure_ascii=True, indent=2)


def equivalent(first, second):
    if isinstance(first, (int, float)) and isinstance(second, (int, float)):
        return math.isclose(first, second, rel_tol=1e-12, abs_tol=1e-8)
    return (first if first is not None else "") == (second if second is not None else "")


def reconcile(google, settings, base, state, before, changes, output):
    after = all_grids(google)
    old_cells = {key: cells(block) for key, block in before.items()}
    new_cells = {key: cells(block) for key, block in after.items()}

    def at(grid, change):
        return grid[change.title].get(change.row, {}).get(change.col, {})

    try:
        for change in changes:
            if change.formula and not equivalent(raw(at(old_cells, change)), raw(at(new_cells, change))):
                raise blocked("Cambió un resultado al preparar la copia.",
                              {"sheet": change.title, "row": change.row, "column": change.col + 1})
        mapping = Mapping.model_validate(base.model_dump() | {
            "headers": HEADERS + list(TECH + LOGICAL_TECH), "logical_delete": True, "trash_approved": True,
            "formula_guards": [{"sheet": title, "range": REGION, "checksum": formula_checksum(after[title])}
                               for title in sorted(AGGREGATES)],
        })
        prepared = Sheets(settings, google=google, mapping=mapping).read(verify=False)
        if len(prepared.active) != len(state.active) or any(row.item["id"] is None for row in prepared.active):
            raise blocked("La cantidad o los identificadores cambiaron en la preparación.")
        mapping.fingerprint = prepared.fingerprint
        write_private(output, mapping.model_dump())
    except (Problem, ValueError, OSError):
        if all(at(new_cells, c).get("userEnteredValue") == c.new.get("userEnteredValue") for c in changes):
            google.batch([c.request(reverse=True) for c in changes])
            print("Se revirtieron las celdas preparadas después de fallar la conciliación.")
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--confirm", help="Huella del dry-run")
    parser.add_argument("--backup", help="Archivo privado nuevo con las celdas afectadas")
    parser.add_argument("--out", help="Archivo privado nuevo de mapeo")
    args = parser.parse_args()
    settings = Settings()
    google = Google(settings, readonly=not bool(args.confirm))
    base, state, before, changes, approval = prepare(google, settings)
    report = {"approval": approval, "movements": len(state.active),
              "undated": sum(row.item["fecha"] is None for row in state.active),
              "formula_changes": sum(change.formula for change in changes)}
    if args.confirm:
        if (args.confirm != approval or settings.writes_enabled or not settings.allow_schema_maintenance or
            not args.backup or not args.out or Path(args.out).exists()):
            raise blocked("Confirma el plan vigente, usa rutas nuevas y habilita solo mantenimiento.")
        for change in changes:
            if change.new == typed("planned-uuid"):
                change.new = typed(str(uuid4()))
        write_private(args.backup, {"target": settings.spreadsheet_id, "changes": [asdict(c) for c in changes]})
        google.batch([change.request() for change in changes])
        reconcile(google, settings, base, state, before, changes, args.out)
        report["prepared"] = True
    print(json.dumps(report))


if __name__ == "__main__":
    try:
        main()
    except Problem as exc:
        print(json.dumps({"code": exc.code, "message": exc.message, "details": exc.details}))
        raise SystemExit(1) from None
