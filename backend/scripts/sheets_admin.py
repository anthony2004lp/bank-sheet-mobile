"""Run from backend using python -m scripts.sheets_admin."""
import argparse
import json
import re
from pathlib import Path
from uuid import uuid4

from app.config import Settings
from app.domain import TECH, Problem, digest
from app.sheets import Google, Mapping, Sheets, a1, blocked, cells, quoted, raw, typed, update


def inspect(google, settings, cap, width):
    meta = google.metadata()
    report = {"locale": meta["properties"], "named_ranges": [r["range"] for r in meta.get("namedRanges", [])],
              "sheets": []}
    ranges, dimensions = [], {}
    for entry in meta["sheets"]:
        props = entry["properties"]
        if props.get("sheetType", "GRID") != "GRID":
            continue
        grid = props["gridProperties"]
        title = props["title"]
        dimensions[title] = (min(cap, grid["rowCount"]), min(width, grid["columnCount"]))
        height, columns = dimensions[title]
        ranges.append(f"{quoted(title)}A1:{a1(columns - 1)}{height}")
    grids = google.grids(ranges)
    for entry in meta["sheets"]:
        props = entry["properties"]
        title = props["title"]
        if title not in dimensions:
            continue
        rows = cells(grids.get(title, []))
        signatures, candidate_headers, formula_refs = {}, [], set()
        known_titles = [e["properties"]["title"] for e in meta["sheets"]]
        for number, row in sorted(rows.items()):
            nonempty = {a1(col): cell for col, cell in row.items() if cell.get("userEnteredValue")}
            if not nonempty:
                continue
            strings = []
            header_like = True
            for column, cell in nonempty.items():
                entered = cell["userEnteredValue"]
                fmt = cell.get("userEnteredFormat", {}).get("numberFormat", {})
                signature = (column, next(iter(entered)), fmt.get("type", ""),
                             cell.get("dataValidation", {}).get("condition", {}).get("type", ""))
                signatures[signature] = signatures.get(signature, 0) + 1
                if "stringValue" in entered:
                    strings.append(entered["stringValue"])
                else:
                    header_like = False
                formula = entered.get("formulaValue", "")
                if formula:
                    formula = re.sub(r'"(?:[^"]|"")*"', '""', formula)
                    functions = tuple(sorted(set(re.findall(r"\b([A-Z][A-Z0-9_.]*)\(", formula))))
                    refs = tuple(name for name in known_titles if f"{name}!" in formula or f"'{name}'!" in formula)
                    formula_refs.add((column, functions, refs, bool(re.search(r"\$?[A-Z]+\$?\d*:\$?[A-Z]+", formula))))
            if number <= 30 and header_like and len(strings) >= 3:
                candidate_headers.append({"row": number, "columns": list(nonempty),
                                          "duplicates": len({x.strip().casefold() for x in strings}) != len(strings)})
        report["sheets"].append(dict(
            title=title, sheet_id=props["sheetId"], grid=props["gridProperties"], sampled=dimensions[title],
            merges=entry.get("merges", []), filter_range=entry.get("basicFilter", {}).get("range"),
            rows_with_values=sum(any(c.get("userEnteredValue") for c in row.values()) for row in rows.values()),
            candidate_headers=candidate_headers,
            column_signatures=[[*key, count] for key, count in sorted(signatures.items())],
            formula_signatures=sorted(formula_refs),
        ))
    return report


def proposal(repo, with_trash):
    m, s = repo.mapping, repo.settings
    state = repo.read(verify=False)
    existing = [h for h in TECH if h in m.headers]
    if existing and existing != list(TECH):
        raise blocked("Hay una migración parcial. Revisa manualmente los encabezados.")
    headers = m.headers if existing else m.headers + list(TECH)
    requests = []
    if not existing:
        meta = repo.google.metadata()
        sheet = next(e["properties"] for e in meta["sheets"] if e["properties"]["sheetId"] == m.sheet_id)
        grid = sheet["gridProperties"]
        if grid["rowCount"] > s.max_rows + 2 or len(headers) > grid["columnCount"]:
            raise blocked("Reserva cuatro columnas libres y revisa el tamaño de la hoja antes de migrar.")
        adjacent = f"{quoted(s.sheet_name)}{a1(len(m.headers))}1:{a1(len(headers)-1)}{grid['rowCount']}"
        for row in cells(repo.google.grids([adjacent])[s.sheet_name]).values():
            if any(c.get("userEnteredValue") or c.get("effectiveValue") or c.get("note") or
                   c.get("dataValidation") for c in row.values()):
                raise blocked("La región propuesta para metadatos contiene datos o reglas.")
        requests.append(update(m.sheet_id, m.header_row, len(m.headers), [typed(h) for h in TECH]))
    if with_trash and state.trash_id is None:
        used = {e["properties"]["sheetId"] for e in repo.google.metadata()["sheets"]}
        trash_id = next(n for n in range(1000, 2147483647) if n not in used)
        requests.extend([
            {"addSheet": {"properties": {"sheetId": trash_id, "title": s.trash_sheet_name,
                                         "gridProperties": {"rowCount": 2, "columnCount": 1}}}},
            update(trash_id, 1, 0, [typed("BSM_ARCHIVE_V1")]),
        ])
    pending = [row for row in state.active if not row.item["id"]]
    approval = digest([state.fingerprint, headers, with_trash,
                       [[row.number, row.original] for row in state.active]])
    return headers, requests, pending, approval


def save_new(path, value):
    with Path(path).open("x", encoding="utf-8") as output:
        json.dump(value, output, ensure_ascii=False, indent=2)
        output.write("\n")


def draft(google, settings, args):
    if (not args.out or not args.header_row or not args.first_row or not args.last_row or
        not args.date_storage or not 5 <= args.columns <= 100):
        raise blocked("Indica archivo de salida, ancho, cabecera, límites y tipo de fecha revisados.")
    info = next((sheet["properties"] for sheet in google.metadata()["sheets"]
                 if sheet["properties"]["title"] == settings.sheet_name), None)
    if info is None or args.columns > info["gridProperties"]["columnCount"]:
        raise blocked("No se encontró la hoja o el ancho no coincide con la rejilla.")
    location = f"{quoted(settings.sheet_name)}A{args.header_row}:{a1(args.columns - 1)}{args.header_row}"
    row = cells(google.grids([location])[settings.sheet_name]).get(args.header_row, {})
    headers = [raw(row.get(index, {})) or "" for index in range(args.columns)]
    fields = dict(pair.split("=", 1) for pair in args.field)
    if len(fields) != len(args.field):
        raise blocked("Evita campos lógicos duplicados al preparar el mapa.")
    return Mapping(sheet_id=info["sheetId"], header_row=args.header_row,
                   first_row=args.first_row, last_row=args.last_row, headers=headers,
                   fields=fields, date_storage=args.date_storage,
                   amount_storage=args.amount_storage).model_dump()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["inspect", "draft", "review", "plan", "apply", "seal", "normalize"])
    parser.add_argument("--target", required=True, help="ID de la copia explícitamente autorizada")
    parser.add_argument("--out")
    parser.add_argument("--with-trash", action="store_true")
    parser.add_argument("--confirm")
    parser.add_argument("--backup-confirmed", action="store_true")
    parser.add_argument("--rows", type=int, default=1000)
    parser.add_argument("--columns", type=int, default=40)
    parser.add_argument("--header-row", type=int)
    parser.add_argument("--first-row", type=int)
    parser.add_argument("--last-row", type=int)
    parser.add_argument("--date-storage", choices=["iso", "serial"])
    parser.add_argument("--amount-storage", choices=["number", "text"], default="number")
    parser.add_argument("--field", action="append", default=[])
    args = parser.parse_args()
    s = Settings()
    if args.target != s.spreadsheet_id:
        raise blocked("El ID explícito no coincide con la configuración.")
    writes = args.command in {"apply", "normalize"}
    if writes and (not s.allow_schema_maintenance or s.writes_enabled or not args.backup_confirmed):
        raise blocked("Acredita un backup, habilita mantenimiento y deshabilita escrituras normales.")
    google = Google(s, readonly=not writes)
    if args.command == "inspect":
        if not (1 <= args.rows <= s.max_rows and 1 <= args.columns <= 100):
            raise blocked("El tamaño de inspección excede el límite.")
        report = inspect(google, s, args.rows, args.columns)
    elif args.command == "draft":
        report = draft(google, s, args)
    else:
        repo = Sheets(s, google=google)
        if args.command == "normalize":
            if args.confirm != "NORMALIZAR":
                raise blocked("Usa --confirm NORMALIZAR después de revisar el libro.")
            report = repo.normalize()
        elif args.command in {"review", "seal"}:
            state = repo.read(verify=False, operations=True)
            report = {"fingerprint": state.fingerprint, "active_rows": len(state.active),
                      "trash_rows": len(state.trash), "missing_ids": sum(not r.item["id"] for r in state.active),
                      "catalog_entries": len(state.catalog["items"]),
                      "operations_logged": len(state.operations or {})}
            if args.command == "seal":
                if not args.out or args.confirm != state.fingerprint:
                    raise blocked("Tras revisar la estructura, confirma la huella con --confirm e indica --out.")
                if repo.mapping.trash_approved and state.trash_id is None:
                    raise blocked("Prepara la papelera antes de aprobarla.")
                save_new(args.out, repo.mapping.model_dump() | {"fingerprint": state.fingerprint})
                return
        else:
            headers, requests, pending, approval = proposal(repo, args.with_trash)
            report = {"approval": approval, "headers_to_add": [h for h in TECH if h not in repo.mapping.headers],
                      "ids_to_assign": len(pending), "structural_requests": len(requests)}
            if args.command == "apply":
                if args.confirm != approval or not args.out or Path(args.out).exists():
                    raise blocked("Confirma el plan vigente e indica un archivo de salida nuevo.")
                generated = {row.number: str(uuid4()) for row in pending}
                requests.extend(update(repo.mapping.sheet_id, row, headers.index("BSM_ID"), [typed(identity)])
                                for row, identity in generated.items())
                google.batch(requests)
                next_map = repo.mapping.model_copy(update={"headers": headers, "fingerprint": None})
                save_new(args.out, next_map.model_dump())
                afterward = Sheets(s, google=google, mapping=next_map).read(verify=False)
                if any(not afterward.find(identity) for identity in generated.values()):
                    raise blocked("No se pudieron verificar todos los UUID asignados.")
                report = {"applied_requests": len(requests), "fingerprint_to_review": afterward.fingerprint}
                args.out = None
    if args.out:
        save_new(args.out, report)
    else:
        print(json.dumps(report, ensure_ascii=True, indent=2))


if __name__ == "__main__":
    try:
        main()
    except Problem as exc:
        print(json.dumps({"error": exc.code, "message": exc.message, "details": exc.details}, ensure_ascii=True))
        raise SystemExit(1) from None
    except (OSError, ValueError):
        print("No se pudo completar el procedimiento. Revisa la configuración y los archivos locales.")
        raise SystemExit(1) from None
