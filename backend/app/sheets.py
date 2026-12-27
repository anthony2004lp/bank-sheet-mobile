import json
import logging
import re
import socket
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from decimal import Decimal
from pathlib import Path
from threading import RLock
from typing import Literal
from uuid import UUID, uuid4

import google_auth_httplib2
import httplib2
from google.auth.exceptions import GoogleAuthError, TransportError
from google.oauth2.service_account import Credentials
from googleapiclient.discovery import build
from googleapiclient.errors import HttpError
from pydantic import BaseModel, ConfigDict, Field, ValidationError, model_validator

from .domain import (ACTIVE_LABEL, DELETED_COL, FIELDS, INACTIVE_LABEL, LOGICAL_TECH,
                     STATUS_COL, TECH, Fields, HistoricalFields, Kind, Problem, digest, movement, now)

log = logging.getLogger("banksheetmobile")
EPOCH = date(1899, 12, 30)
TRASH_HEADER = "BSM_ARCHIVE_V1"
OPERATIONS_HEADERS = (
    "BSM_OPERATION_ID",
    "BSM_ENTITY_ID",
    "BSM_ACTION",
    "BSM_REQUEST_HASH",
    "BSM_EXPECTED_REVISION",
    "BSM_RESULT_REVISION",
    "BSM_RESULT_STATE",
    "BSM_RESULT_JSON",
    "BSM_RECORDED_AT",
)
OPERATIONS_ACTIONS = {"CREATE", "UPDATE", "DELETE", "RESTORE"}
LOCK = RLock()
CELL_FIELDS = "userEnteredValue,effectiveValue,userEnteredFormat,dataValidation,note,textFormatRuns"
WRITABLE_CELL = ("userEnteredValue", "userEnteredFormat", "dataValidation", "note", "textFormatRuns")


def blocked(message="Revisa el mapeo y la estructura del libro.", details=None):
    return Problem(503, "schema_unprepared", message, details)


class Catalog(BaseModel):
    model_config = ConfigDict(extra="forbid")
    range: str = Field(pattern=r"^[A-Z]+[1-9][0-9]*:[A-Z]+[1-9][0-9]*$")
    category_column: int = Field(ge=0, le=99)
    type_column: int | None = Field(None, ge=0, le=99)

    @model_validator(mode="after")
    def bounded(self):
        left, first, right, last = re.fullmatch(r"([A-Z]+)(\d+):([A-Z]+)(\d+)", self.range).groups()

        def index(label):
            value = 0
            for letter in label:
                value = value * 26 + ord(letter) - 64
            return value - 1
        start, end = index(left), index(right)
        selected = [self.category_column] + ([] if self.type_column is None else [self.type_column])
        if not (0 <= start <= end < 100 and 0 <= int(last) - int(first) < 5000 and
                all(start <= column <= end for column in selected)):
            raise ValueError("Rango de catálogo inválido")
        return self


class FormulaGuard(BaseModel):
    model_config = ConfigDict(extra="forbid")
    sheet: str = Field(min_length=1, max_length=100)
    range: str = Field(pattern=r"^[A-Z]{1,3}[1-9][0-9]{0,4}:[A-Z]{1,3}[1-9][0-9]{0,4}$")
    checksum: str = Field(pattern=r"^[a-f0-9]{64}$")


class Mapping(BaseModel):
    model_config = ConfigDict(extra="forbid")
    sheet_id: int = Field(ge=0)
    header_row: int = Field(ge=1)
    first_row: int = Field(ge=2)
    last_row: int = Field(ge=2)
    headers: list[str] = Field(min_length=5, max_length=100)
    fields: dict[str, str]
    date_storage: Literal["serial", "iso"]
    amount_storage: Literal["number", "text"] = "number"
    type_labels: dict[str, str] = {"Entrada": "Entrada", "Salida": "Salida"}
    type_aliases: dict[str, Kind] = Field(default_factory=dict)
    period_column: str | None = None
    catalog: Catalog | None = None
    allow_free_category: bool = False
    template_row: int | None = Field(None, ge=1)
    formula_columns: list[str] = []
    boundary_rows: list[int] = []
    trash_approved: bool = False
    logical_delete: bool = False
    formula_guards: list[FormulaGuard] = Field(default_factory=list, max_length=20)
    fingerprint: str | None = Field(None, pattern=r"^[a-f0-9]{64}$")

    @model_validator(mode="after")
    def check(self):
        headers = [header for header in self.headers if header]
        if (self.header_row >= self.first_row or self.first_row > self.last_row
            or len({h.casefold() for h in headers}) != len(headers)
            or set(self.fields) != set(FIELDS) or len(set(self.fields.values())) != len(FIELDS)
            or not set(self.fields.values()) <= set(headers) - set(TECH + LOGICAL_TECH)
            or set(self.type_labels) != {"Entrada", "Salida"}
            or len({canonical_key(v) for v in self.type_labels.values() if v.strip()}) != 2
            or not set(self.formula_columns) <= set(headers) - set(self.fields.values()) - set(TECH + LOGICAL_TECH)
            or (self.logical_delete and not set(LOGICAL_TECH) <= set(headers))
            or (self.formula_guards and not self.logical_delete)
            or len({guard.sheet for guard in self.formula_guards}) != len(self.formula_guards)
            or (self.period_column is not None and self.period_column not in
                set(headers) - set(self.fields.values()) - set(TECH + LOGICAL_TECH) - set(self.formula_columns))
            or any(row <= 0 or self.first_row <= row <= self.last_row for row in self.boundary_rows)
            or len(self.boundary_rows) > 20
            or (self.template_row is not None and
                (self.template_row == self.header_row or self.first_row <= self.template_row <= self.last_row))
            or (self.formula_columns and self.template_row is None)):
            raise ValueError("Mapeo incoherente")
        return self


def canonical_key(value):
    return str(value).strip().casefold()


def normalized_type(value, mapping):
    key = canonical_key(value)
    for kind, label in mapping.type_labels.items():
        if key == canonical_key(label):
            return kind
    for label, kind in mapping.type_aliases.items():
        if key == canonical_key(label):
            return kind
    if key in {"entrada", "ingreso", "ingresos", "entradas"}:
        return "Entrada"
    if key in {"salida", "gasto", "gastos", "egreso", "egresos", "salidas"}:
        return "Salida"
    raise ValueError("Tipo inválido")


def clean_setting(value):
    if value is None:
        return ""
    if hasattr(value, "get_secret_value"):
        value = value.get_secret_value()
    return value.strip().lstrip("\ufeff") if isinstance(value, str) else str(value).strip()


def parse_google_credentials(raw):
    info = json.loads(clean_setting(raw))
    if isinstance(info, str):
        info = json.loads(info)
    if not isinstance(info, dict):
        raise ValueError("La credencial debe ser un objeto JSON")
    key = info.get("private_key")
    if isinstance(key, str) and "\\n" in key:
        info = dict(info, private_key=key.replace("\\n", "\n"))
    return info


def google_credential_source(settings):
    if clean_setting(settings.google_creds_json):
        return "env_json"
    if clean_setting(settings.google_creds_path):
        return "file"
    return "none"


def _google_error_info(exc):
    content = getattr(exc, "content", b"")
    text = content.decode("utf-8", "replace") if isinstance(content, (bytes, bytearray)) else str(content or "")
    status, reasons, message = "", set(), ""
    try:
        payload = json.loads(text)
    except (TypeError, ValueError):
        return status, reasons, message
    error = payload.get("error") if isinstance(payload, dict) else None
    if not isinstance(error, dict):
        return status, reasons, message
    if isinstance(error.get("status"), str):
        status = error["status"]
    if isinstance(error.get("message"), str):
        message = error["message"].casefold()
    entries = error.get("errors")
    if isinstance(entries, list):
        for entry in entries:
            if not isinstance(entry, dict):
                continue
            for key in ("reason", "domain"):
                value = entry.get(key)
                if isinstance(value, str):
                    reasons.add(value)
    return status, reasons, message


class Google:
    QUOTA_REASONS = {
        "rateLimitExceeded", "userRateLimitExceeded", "quotaExceeded", "dailyLimitExceeded",
        "RATE_LIMIT_EXCEEDED", "RESOURCE_EXHAUSTED",
    }
    DISABLED_REASONS = {"accessNotConfigured", "SERVICE_DISABLED", "serviceDisabled"}

    def __init__(self, settings, readonly=False):
        self.settings = settings
        if not clean_setting(settings.spreadsheet_id):
            raise Problem(503, "google_unconfigured", "Falta configurar el libro de Google Sheets.",
                          {"reason": "spreadsheet_id_missing"})
        source = google_credential_source(settings)
        if source == "none":
            raise Problem(503, "google_unconfigured", "Configura la credencial de Google Sheets del servidor.",
                          {"reason": "credentials_missing"})
        if source == "env_json" and clean_setting(settings.google_creds_path):
            log.warning("GOOGLE_CREDS_JSON y GOOGLE_CREDS_PATH están definidas; se usa GOOGLE_CREDS_JSON")
        scope = "https://www.googleapis.com/auth/spreadsheets"
        if readonly or not (settings.writes_enabled or settings.allow_schema_maintenance):
            scope += ".readonly"
        if source == "env_json":
            try:
                info = parse_google_credentials(settings.google_creds_json)
                creds = Credentials.from_service_account_info(info, scopes=[scope])
            except (ValueError, TypeError, KeyError, GoogleAuthError):
                log.warning("La variable GOOGLE_CREDS_JSON no contiene una credencial válida")
                raise Problem(503, "google_credentials_invalid",
                              "La credencial JSON de Google del servidor no es válida.",
                              {"source": "env_json"}) from None
        else:
            try:
                creds = Credentials.from_service_account_file(
                    clean_setting(settings.google_creds_path), scopes=[scope])
            except (OSError, ValueError, TypeError, KeyError, GoogleAuthError):
                log.warning("No se pudo cargar GOOGLE_CREDS_PATH")
                raise Problem(503, "google_credentials_invalid",
                              "No se pudo leer la credencial de Google del servidor.",
                              {"source": "file"}) from None
        try:
            transport = google_auth_httplib2.AuthorizedHttp(
                creds, http=httplib2.Http(timeout=settings.google_timeout_seconds))
            self.api = build("sheets", "v4", http=transport, cache_discovery=False).spreadsheets()
        except (ValueError, TypeError, OSError, GoogleAuthError):
            raise Problem(503, "google_credentials_invalid",
                          "No se pudo inicializar el cliente de Google Sheets.") from None

    def execute(self, request, action="read"):
        try:
            return request.execute(num_retries=0)
        except HttpError as exc:
            resp = getattr(exc, "resp", None)
            status = getattr(resp, "status", None)
            try:
                status = int(status) if status is not None else None
            except (TypeError, ValueError):
                status = None
            raw_retry = resp.get("retry-after", "") if hasattr(resp, "get") else ""
            retry = int(raw_retry) if (isinstance(raw_retry, str) and raw_retry.isascii()
                                       and raw_retry.isdigit() and len(raw_retry) < 10) else None
            label, reasons, message = _google_error_info(exc)
            if (status == 429 or label == "RESOURCE_EXHAUSTED" or reasons & self.QUOTA_REASONS
                    or "quota exceeded" in message):
                raise Problem(429, "google_quota", "Google Sheets limitó las solicitudes.", retry=retry) from None
            if status == 401 or label == "UNAUTHENTICATED":
                raise Problem(503, "google_auth",
                              "Google rechazó la autenticación de la cuenta de servicio.") from None
            if status == 403:
                if (label == "SERVICE_DISABLED" or reasons & self.DISABLED_REASONS
                        or "has not been used in project" in message or "it is disabled" in message
                        or "api is not enabled" in message):
                    raise Problem(503, "google_api_disabled",
                                  "La API de Google Sheets no está habilitada en el proyecto de Google Cloud.") from None
                raise Problem(503, "google_permission",
                              "La cuenta de servicio no tiene permiso sobre el libro de Google Sheets.") from None
            if status == 404 or label == "NOT_FOUND":
                if "unable to parse range" in message or "range not found" in message:
                    code = "google_write_error" if action == "write" else "google_read_error"
                    raise Problem(503, code,
                                  "Google Sheets rechazó la operación sobre el rango configurado.") from None
                raise Problem(503, "google_spreadsheet_not_found",
                              "No se encontró el libro configurado. Revisa SPREADSHEET_ID y el acceso de la cuenta de servicio.") from None
            if status is None or status >= 500:
                raise Problem(503, "google_unavailable", "Google Sheets no está disponible.", retry=retry) from None
            if action == "write":
                raise Problem(503, "google_write_error",
                              "Google Sheets rechazó la operación de escritura.") from None
            raise Problem(503, "google_read_error",
                          "Google Sheets rechazó la lectura del libro configurado.") from None
        except TransportError:
            raise Problem(503, "google_unavailable", "No se pudo comunicar con Google Sheets.") from None
        except GoogleAuthError:
            raise Problem(503, "google_auth",
                          "Google rechazó la autenticación de la cuenta de servicio.") from None
        except (OSError, socket.timeout, httplib2.HttpLib2Error):
            raise Problem(503, "google_unavailable", "No se pudo comunicar con Google Sheets.") from None

    def metadata(self):
        return self.execute(self.api.get(
            spreadsheetId=self.settings.spreadsheet_id,
            fields="properties(locale,timeZone),namedRanges(namedRangeId,range),"
                   "sheets(properties,merges,basicFilter,filterViews,protectedRanges,tables)"),
            "metadata")

    def grids(self, ranges):
        result = self.execute(self.api.get(
            spreadsheetId=self.settings.spreadsheet_id, ranges=ranges,
            fields=f"sheets(properties(sheetId,title),data(startRow,startColumn,rowData(values({CELL_FIELDS}))))"),
            "read")
        return {sheet["properties"]["title"]: sheet.get("data", []) for sheet in result["sheets"]}

    def batch(self, requests):
        if requests:
            self.execute(self.api.batchUpdate(
                spreadsheetId=self.settings.spreadsheet_id, body={"requests": requests}), "write")


def a1(index):
    name = ""
    while index >= 0:
        index, remainder = divmod(index, 26)
        name = chr(65 + remainder) + name
        index -= 1
    return name


def quoted(title):
    return "'" + title.replace("'", "''") + "'!"


def cells(blocks):
    result = {}
    for block in blocks:
        for row, entry in enumerate(block.get("rowData", []), block.get("startRow", 0) + 1):
            start = block.get("startColumn", 0)
            result.setdefault(row, {})
            result[row].update({col: cell for col, cell in enumerate(entry.get("values", []), start)})
    return result


def formula_checksum(blocks):
    return digest([[row, col, formula] for row, columns in sorted(cells(blocks).items())
                   for col, cell in sorted(columns.items())
                   if (formula := cell.get("userEnteredValue", {}).get("formulaValue"))])


def raw(cell, key="effectiveValue"):
    value = cell.get(key, {})
    if "errorValue" in value:
        raise ValueError("Error de celda")
    return next(iter(value.values()), None)


def typed(value):
    if value is None:
        return {}
    key = "numberValue" if isinstance(value, (float, int)) else "stringValue"
    return {"userEnteredValue": {key: value}}


def update(sheet, row, col, values, fields="userEnteredValue"):
    return {"updateCells": {"start": {"sheetId": sheet, "rowIndex": row - 1, "columnIndex": col},
                            "rows": [{"values": values}], "fields": fields}}


def uuid_text(value):
    parsed = UUID(value)
    if parsed.version != 4 or str(parsed) != value:
        raise ValueError("UUID inválido")
    return value


@dataclass
class Row:
    number: int
    item: dict
    last_op: str | None
    original: list
    slot_guard: str | None = None


@dataclass
class Operation:
    operation_id: str
    entity_id: str
    action: str
    request_hash: str
    expected_revision: str | None
    result_revision: str
    result_state: str
    result_item: dict
    recorded_at: str


@dataclass
class State:
    active: list[Row]
    trash: list[Row]
    empty: list[int]
    catalog: dict
    fingerprint: str
    trash_id: int | None
    trash_free: int | None
    precomputed: dict[int, set[str]]
    operations_id: int | None = None
    operations_available: bool = False
    operations: dict[str, Operation] | None = None

    def find(self, identity):
        return next((row for row in self.active + self.trash if row.item["id"] == identity), None)

    def snapshot(self):
        active = sorted((row.item for row in self.active), key=lambda m: m["id"] or m["local_key"])
        trash = sorted((row.item for row in self.trash), key=lambda m: m["id"])
        data = dict(movimientos=active, papelera=trash, catalogos=self.catalog,
                    schema_version=self.fingerprint)
        warning = sum(not item["editable"] for item in active)
        return dict(data, complete=True, snapshot_id=digest(data), fetched_at=now(),
                    warnings=[{"code": "missing_id", "count": warning}] if warning else [])


class Sheets:
    def __init__(self, settings, google=None, mapping=None):
        self.settings = settings
        if len({settings.sheet_name, settings.catalog_sheet_name, settings.trash_sheet_name,
                settings.operations_sheet_name}) != 4:
            raise blocked("Las hojas activas, catálogo, papelera y operaciones deben ser distintas.")
        self.google = google or Google(settings)
        try:
            self.mapping = mapping or Mapping.model_validate_json(
                Path(settings.sheet_mapping_path).read_text(encoding="utf-8-sig"))
        except (OSError, ValueError):
            raise blocked("Configura un mapeo revisado del libro.") from None

    def grids(self, operations=False):
        s, m = self.settings, self.mapping
        meta = self.google.metadata()
        sheets = {p["properties"]["title"]: p for p in meta["sheets"]}
        missing = []
        if s.sheet_name not in sheets:
            missing.append("movimientos")
        if m.catalog and s.catalog_sheet_name not in sheets:
            missing.append("catalogos")
        if m.trash_approved and not m.logical_delete and s.trash_sheet_name not in sheets:
            missing.append("papelera")
        if any(guard.sheet not in sheets for guard in m.formula_guards):
            missing.append("resumen_formulas")
        if missing:
            raise Problem(503, "google_sheet_missing",
                          "No existe una pestaña necesaria en el libro de Google Sheets.",
                          {"missing": missing})
        active = sheets.get(s.sheet_name, {}).get("properties", {})
        active_rows = active.get("gridProperties", {}).get("rowCount", 0)
        active_width = active.get("gridProperties", {}).get("columnCount", 0)
        if (active.get("sheetId") != m.sheet_id or
            not max(m.last_row, m.template_row or 0, *m.boundary_rows) <= active_rows <= 25000 or
            active_width < len(m.headers) or (m.trash_approved and active_width > 100) or
            m.last_row - m.first_row + 1 > s.max_rows):
            raise blocked("La región de movimientos no coincide con el mapeo o excede el límite.")
        trash = sheets.get(s.trash_sheet_name, {}).get("properties")
        trash_size = trash["gridProperties"]["rowCount"] if trash else 0
        operations_sheet = sheets.get(s.operations_sheet_name, {}).get("properties")
        if operations_sheet is not None:
            ops_grid = operations_sheet.get("gridProperties", {})
            if (operations_sheet.get("sheetType", "GRID") != "GRID"
                or ops_grid.get("rowCount", 0) < 1
                or ops_grid.get("columnCount", 0) < len(OPERATIONS_HEADERS)):
                raise blocked("La pestaña del registro de operaciones no tiene la estructura preparada.")
        prefix, end = quoted(s.sheet_name), a1(len(m.headers) - 1)
        ranges = [f"{prefix}A{m.header_row}:{end}{m.header_row}",
                  f"{prefix}A{m.first_row}:{end}{m.last_row}"]
        id_col = m.headers.index("BSM_ID") if "BSM_ID" in m.headers else None
        if id_col is not None:
            label = a1(id_col)
            ranges.append(f"{prefix}{label}1:{label}{active_rows}")
        if m.trash_approved and len(m.headers) < active_width:
            ranges.append(f"{prefix}{a1(len(m.headers))}{m.first_row}:{a1(active_width - 1)}{m.last_row}")
        if m.template_row:
            ranges.append(f"{prefix}A{m.template_row}:{end}{m.template_row}")
        for row in sorted(set(m.boundary_rows) - {m.template_row, m.header_row}):
            ranges.append(f"{prefix}A{row}:{end}{row}")
        if m.catalog:
            ranges.append(quoted(s.catalog_sheet_name) + m.catalog.range)
        if trash:
            if trash_size > s.max_rows + 2:
                raise blocked("La papelera excede el límite configurado.")
            ranges.append(f"{quoted(s.trash_sheet_name)}A1:A{trash_size}")
        if operations_sheet is not None:
            width = a1(len(OPERATIONS_HEADERS) - 1)
            if operations:
                ranges.append(f"{quoted(s.operations_sheet_name)}A1:{width}{operations_sheet['gridProperties']['rowCount']}")
            else:
                ranges.append(quoted(s.operations_sheet_name) + f"A1:{width}1")
        for guard in m.formula_guards:
            if guard.sheet in {s.sheet_name, s.catalog_sheet_name, s.trash_sheet_name,
                               s.operations_sheet_name}:
                raise blocked("La protección de fórmulas debe referirse a una hoja de resumen existente.")
            ranges.append(quoted(guard.sheet) + guard.range)
        result = self.google.grids(ranges)
        for guard in m.formula_guards:
            if guard.sheet not in result or formula_checksum(result[guard.sheet]) != guard.checksum:
                raise blocked("Cambiaron las fórmulas aprobadas que excluyen movimientos inactivos.")
        expected_titles = ([s.sheet_name] + ([s.catalog_sheet_name] if m.catalog else []) +
                           ([s.trash_sheet_name] if trash else []) +
                           ([s.operations_sheet_name] if operations_sheet is not None else []))
        if any(title not in result for title in expected_titles):
            raise blocked("Google Sheets devolvió una lectura incompleta.")
        if operations_sheet is not None:
            operation_rows = cells(result[s.operations_sheet_name])
            operation_headers = [raw(operation_rows.get(1, {}).get(i, {})) or ""
                                 for i in range(len(OPERATIONS_HEADERS))]
            if operation_headers != list(OPERATIONS_HEADERS):
                raise blocked("Los encabezados del registro de operaciones cambiaron.")
        grid = cells(result[s.sheet_name])
        if id_col is not None:
            for number, row in grid.items():
                if number != m.header_row and not m.first_row <= number <= m.last_row:
                    if row.get(id_col, {}).get("userEnteredValue"):
                        raise blocked("Hay un identificador fuera de la región contable.", {"row": number})
        if m.trash_approved:
            for number, row in grid.items():
                if m.first_row <= number <= m.last_row and any(
                    column >= len(m.headers) and cell.get("userEnteredValue") for column, cell in row.items()
                ):
                    raise blocked("Una fila contiene celdas fuera del ancho aprobado para la papelera.", {"row": number})
        headers = [raw(grid.get(m.header_row, {}).get(i, {})) or "" for i in range(len(m.headers))]
        if headers != m.headers:
            raise blocked("Los encabezados cambiaron.")
        template = grid.get(m.template_row, {})
        for name in m.formula_columns:
            if "formulaValue" not in template.get(headers.index(name), {}).get("userEnteredValue", {}):
                raise blocked("Falta una fórmula en la plantilla aprobada.")
        exclude = {"fingerprint"}
        for field in ("logical_delete", "formula_guards", "type_aliases", "period_column"):
            if not getattr(m, field):
                exclude.add(field)
        structural = {
            "binding": digest(s.spreadsheet_id),
            "mapping": m.model_dump(exclude=exclude),
            "properties": meta.get("properties"),
            "named_ranges": sorted(meta.get("namedRanges", []), key=lambda r: r["namedRangeId"]),
            "sheets": [
                {k: entry[k] for k in ("merges", "protectedRanges", "tables") if k in entry}
                | {"filter_range": entry.get("basicFilter", {}).get("range"),
                   "filter_views": [v.get("range") for v in entry.get("filterViews", [])]}
                | {"id": entry["properties"]["sheetId"], "title": title}
                for title, entry in sorted(sheets.items()) if title != s.trash_sheet_name
            ],
            "template": {col: {k: cell[k] for k in WRITABLE_CELL if k in cell}
                         for col, cell in template.items()},
            "active_grid_size": active.get("gridProperties", {}).get("rowCount"),
            "boundary_cells": {row: {col: cell.get("userEnteredValue")
                                     for col, cell in grid.get(row, {}).items()
                                     if cell.get("userEnteredValue")}
                               for row in m.boundary_rows},
            "trash_id": trash["sheetId"] if trash else None,
        }
        return grid, result, trash, digest(structural), operations_sheet

    def diagnose(self):
        s, m = self.settings, self.mapping
        meta = self.google.metadata()
        sheets = {p["properties"]["title"]: p for p in meta.get("sheets", [])}
        checks = {
            "authenticated": True,
            "spreadsheet_accessible": True,
            "sheets": {
                "movimientos": s.sheet_name in sheets,
                "catalogos": s.catalog_sheet_name in sheets,
                "papelera": s.trash_sheet_name in sheets,
                "operaciones": s.operations_sheet_name in sheets,
            },
            "formula_sheets_present": all(guard.sheet in sheets for guard in m.formula_guards),
            "structure_ready": None,
        }
        required = []
        if s.sheet_name not in sheets:
            required.append("movimientos")
        if m.catalog and s.catalog_sheet_name not in sheets:
            required.append("catalogos")
        if m.trash_approved and not m.logical_delete and s.trash_sheet_name not in sheets:
            required.append("papelera")
        if s.writes_enabled and s.operations_sheet_name not in sheets:
            required.append("operaciones")
        if not checks["formula_sheets_present"]:
            required.append("resumen_formulas")
        if required:
            return {"ok": False, "error_code": "google_sheet_missing",
                    "error_message": "No existe una pestaña necesaria en el libro de Google Sheets.",
                    "checks": checks, "details": {"missing": required}}
        try:
            self.read(operations=True)
        except Problem as exc:
            return {"ok": False, "error_code": exc.code, "error_message": exc.message,
                    "checks": checks, "details": exc.details}
        checks["structure_ready"] = True
        return {"ok": True, "error_code": None, "error_message": None,
                "checks": checks, "details": None}

    def decode(self, original, number):
        m = self.mapping
        data = {field: original[m.headers.index(name)] for field, name in m.fields.items()}
        if any("formulaValue" in cell.get("userEnteredValue", {}) for cell in data.values()):
            raise ValueError("Fórmula en un campo editable")
        values = {field: raw(cell) for field, cell in data.items()}
        meta = {name: raw(original[m.headers.index(name)]) if name in m.headers else None
                for name in TECH + LOGICAL_TECH}
        if all(value in (None, "") for value in values.values()):
            if any(meta.values()):
                raise ValueError("Fila con metadatos huérfanos")
            return None
        period = raw(original[m.headers.index(m.period_column)]) if m.period_column else None
        if m.period_column and (not isinstance(period, str) or
                                not re.fullmatch(r"\d{4}-(0[1-9]|1[0-2])", period)):
            raise ValueError("Periodo contable inválido")
        if period and values["fecha"] in (None, ""):
            values["fecha"] = None
        elif m.date_storage == "serial":
            serial = values["fecha"]
            if not isinstance(serial, (int, float)) or int(serial) != serial:
                raise ValueError("Fecha serial inválida")
            values["fecha"] = (EPOCH + timedelta(days=int(serial))).isoformat()
        values["tipo"] = normalized_type(values["tipo"], m)
        if isinstance(values["monto"], bool) or values["monto"] is None:
            raise ValueError("Importe inválido")
        values["monto"] = str(values["monto"])
        values["descripcion"] = values["descripcion"] if values["descripcion"] is not None else ""
        identity = uuid_text(meta["BSM_ID"]) if meta["BSM_ID"] else None
        for key in ("BSM_CREATED_AT", "BSM_UPDATED_AT", DELETED_COL):
            if meta[key] and (not isinstance(meta[key], str) or not datetime.fromisoformat(meta[key]).tzinfo):
                raise ValueError("Metadato de fecha inválido")
        if meta["BSM_LAST_OP"] and not isinstance(meta["BSM_LAST_OP"], str):
            raise ValueError("Metadato de operación inválido")
        state = "activo"
        if m.logical_delete:
            if meta[STATUS_COL] not in (None, "", ACTIVE_LABEL, INACTIVE_LABEL):
                raise ValueError("Estado del movimiento inválido")
            if meta[STATUS_COL] == INACTIVE_LABEL:
                if not identity:
                    raise ValueError("Movimiento inactivo sin UUID")
                state = "papelera"
        schema = HistoricalFields if values["fecha"] is None and period else Fields
        item = movement(identity, schema.model_validate(values), state=state,
                        created=meta["BSM_CREATED_AT"] or None, updated=meta["BSM_UPDATED_AT"] or None,
                        deleted=meta[DELETED_COL] or None, period=period)
        if not identity:
            item["local_key"] = f"unidentified:{item['revision']}:{number}"
        return Row(number, item, meta["BSM_LAST_OP"], original)

    def parse_operations(self, grid):
        rows, operations = cells(grid), {}
        for number, row in sorted(rows.items()):
            if number == 1:
                continue
            cells_in_row = [row.get(index, {}) for index in range(len(OPERATIONS_HEADERS))]
            try:
                values = [raw(cell) for cell in cells_in_row]
            except (TypeError, ValueError):
                raise blocked("Hay una fila inválida en el registro de operaciones.",
                              {"row": number}) from None
            if all(value in (None, "") for value in values):
                continue
            try:
                if any("formulaValue" in cell.get("userEnteredValue", {}) for cell in cells_in_row):
                    raise ValueError
                op_id = uuid_text(values[0]) if isinstance(values[0], str) else None
                entity_id = uuid_text(values[1]) if isinstance(values[1], str) else None
                action = values[2] if isinstance(values[2], str) else None
                request_hash = values[3] if isinstance(values[3], str) else None
                expected_revision = values[4]
                result_revision = values[5] if isinstance(values[5], str) else None
                result_state = values[6] if isinstance(values[6], str) else None
                result_json = values[7] if isinstance(values[7], str) else None
                recorded_at = values[8] if isinstance(values[8], str) else None
                if (not op_id or not entity_id or action not in OPERATIONS_ACTIONS
                    or not request_hash or not re.fullmatch(r"[0-9a-f]{64}", request_hash)
                    or expected_revision not in (None, "") and (
                        not isinstance(expected_revision, str)
                        or not re.fullmatch(r"[0-9a-f]{64}", expected_revision))
                    or not result_revision or not re.fullmatch(r"[0-9a-f]{64}", result_revision)
                    or result_state not in {"activo", "papelera"}
                    or result_state != ("papelera" if action == "DELETE" else "activo")
                    or not result_json or not recorded_at
                    or not datetime.fromisoformat(recorded_at).tzinfo
                    or op_id in operations):
                    raise ValueError
                item = json.loads(result_json)
                required = {"id", "fecha", "tipo", "categoria", "monto", "descripcion",
                            "revision", "created_at", "updated_at", "estado", "editable"}
                optional = {"periodo", "deleted_at"}
                if (not isinstance(item, dict) or not required <= set(item)
                    or set(item) - required - optional
                    or item.get("id") != entity_id or item.get("revision") != result_revision
                    or item.get("estado") != result_state or item.get("editable") is not True):
                    raise ValueError
                period = item.get("periodo")
                if period is not None and not re.fullmatch(r"\d{4}-(0[1-9]|1[0-2])", period):
                    raise ValueError
                for key in ("created_at", "updated_at", "deleted_at"):
                    value = item.get(key)
                    if value is not None and (
                        not isinstance(value, str) or not datetime.fromisoformat(value).tzinfo
                    ):
                        raise ValueError
                schema = HistoricalFields if item["fecha"] is None and period else Fields
                fields = schema.model_validate({field: item[field] for field in FIELDS})
                expected_item = movement(entity_id, fields, state=result_state,
                                         created=item["created_at"], updated=item["updated_at"],
                                         deleted=item.get("deleted_at"), period=period)
                if item != expected_item:
                    raise ValueError
                operations[op_id] = Operation(
                    op_id, entity_id, action, request_hash,
                    None if expected_revision in (None, "") else expected_revision,
                    result_revision, result_state, item, recorded_at)
            except (AttributeError, TypeError, ValueError, OverflowError):
                raise blocked("Hay una fila inválida en el registro de operaciones.",
                              {"row": number}) from None
        return operations

    def append_operation_request(self, operations_id, operation):
        values = [
            typed(operation.operation_id),
            typed(operation.entity_id),
            typed(operation.action),
            typed(operation.request_hash),
            typed(operation.expected_revision),
            typed(operation.result_revision),
            typed(operation.result_state),
            typed(json.dumps(operation.result_item, ensure_ascii=False, separators=(",", ":"))),
            typed(operation.recorded_at),
        ]
        return {"appendCells": {"sheetId": operations_id, "rows": [{"values": values}],
                                "fields": "userEnteredValue"}}

    def read(self, verify=True, operations=False):
        m, s = self.mapping, self.settings
        active_grid, grids, trash, fingerprint, operations_sheet = self.grids(operations=operations)
        if verify and fingerprint != m.fingerprint:
            raise blocked("La huella de estructura no coincide con la revisión autorizada.")
        active, archived, empty, ids, precomputed = [], [], [], {}, {}
        for number in range(m.first_row, m.last_row + 1):
            originals = [active_grid.get(number, {}).get(i, {}) for i in range(len(m.headers))]
            try:
                row = self.decode(originals, number)
            except (TypeError, ValueError, OverflowError):
                raise blocked("Hay una fila inválida en la región de movimientos.", {"row": number}) from None
            if row:
                (archived if row.item["estado"] == "papelera" else active).append(row)
            elif all(not cell.get("note") and not cell.get("textFormatRuns") and
                     (not cell.get("userEnteredValue") or
                      (m.headers[i] in m.formula_columns and "formulaValue" in cell["userEnteredValue"]))
                     for i, cell in enumerate(originals)):
                empty.append(number)
                precomputed[number] = {m.headers[i] for i, cell in enumerate(originals)
                                       if "formulaValue" in cell.get("userEnteredValue", {})}
        trash_free = None
        if trash:
            trash_grid = cells(grids[s.trash_sheet_name])
            if raw(trash_grid.get(1, {}).get(0, {})) != TRASH_HEADER:
                raise blocked("Encabezado de papelera inválido.")
            trash_free = next((row for row in range(2, trash["gridProperties"]["rowCount"] + 1)
                               if not trash_grid.get(row, {}).get(0, {}).get("userEnteredValue")), None)
            for number, row in sorted(trash_grid.items()):
                if number == 1 or not row.get(0, {}).get("userEnteredValue"):
                    continue
                if m.logical_delete:
                    raise blocked("Restaura la papelera física antes de habilitar la desactivación en fila.")
                try:
                    archive = json.loads(raw(row[0]))
                    item = archive["item"]
                    identity = uuid_text(item["id"])
                    schema = HistoricalFields if item["fecha"] is None and item.get("periodo") else Fields
                    expected = movement(identity, schema.model_validate({f: item[f] for f in FIELDS}),
                                        state="papelera", created=item["created_at"], updated=item["updated_at"],
                                        deleted=item.get("deleted_at"), period=item.get("periodo"))
                    slot = archive["slot"]
                    if (item != expected or len(archive["cells"]) != len(m.headers) or type(slot) is not int
                        or not m.first_row <= slot <= m.last_row or any(r.slot_guard == slot for r in archived)
                        or not isinstance(archive["op"], str)
                        or any(not isinstance(c, dict) or not set(c) <= set(WRITABLE_CELL) for c in archive["cells"])):
                        raise ValueError
                    archived.append(Row(number, item, archive["op"], archive["cells"], slot))
                except (AttributeError, IndexError, KeyError, TypeError, ValueError):
                    raise blocked("Hay una fila inválida en la papelera.", {"row": number}) from None
        for row in active + archived:
            identity = row.item["id"]
            if identity and identity in ids:
                raise blocked("UUID duplicado. Corrige las filas antes de sincronizar.",
                              {"rows": [ids[identity], row.number]})
            if identity:
                ids[identity] = row.number
        categories = set()
        if m.catalog:
            try:
                for columns in cells(grids[s.catalog_sheet_name]).values():
                    name = raw(columns.get(m.catalog.category_column, {}))
                    if name is None or name == "":
                        continue
                    if not isinstance(name, str) or not name.strip() or len(name.strip()) > 160:
                        raise ValueError
                    kind = (normalized_type(raw(columns.get(m.catalog.type_column, {})), m)
                            if m.catalog.type_column is not None else "")
                    categories.add((kind, name.strip()))
            except (TypeError, ValueError):
                raise blocked("Revisa el rango de categorías configurado.") from None
        entries = [{"tipo": kind or None, "categoria": name} for kind, name in sorted(categories)]
        catalog = dict(items=entries, allow_free=m.allow_free_category, version=digest(entries))
        parsed_operations = (self.parse_operations(grids[s.operations_sheet_name])
                             if operations and operations_sheet is not None else None)
        return State(active, archived, empty, catalog, fingerprint, trash["sheetId"] if trash else None,
                     trash_free, precomputed,
                     operations_sheet["sheetId"] if operations_sheet is not None else None,
                     operations_sheet is not None, parsed_operations)

    def write_values(self, number, values):
        return [update(self.mapping.sheet_id, number, self.mapping.headers.index(name), [typed(value)])
                for name, value in values.items()]

    def input_cells(self, fields):
        m = self.mapping
        data = fields.model_dump(mode="json")
        if fields.fecha is not None and m.date_storage == "serial":
            data["fecha"] = (fields.fecha - EPOCH).days
        if m.amount_storage == "number":
            data["monto"] = float(Decimal(fields.monto))
        data["tipo"] = m.type_labels[fields.tipo]
        entered = {m.fields[key]: value for key, value in data.items()}
        if m.period_column and fields.fecha is not None:
            entered[m.period_column] = fields.fecha.isoformat()[:7]
        return entered

    def template_copy(self, number, existing):
        m = self.mapping
        return [{"copyPaste": {"source": self.grid_range(m.template_row, m.headers.index(name)),
                               "destination": self.grid_range(number, m.headers.index(name)),
                               "pasteType": "PASTE_FORMULA", "pasteOrientation": "NORMAL"}}
                for name in m.formula_columns if name not in existing]

    def grid_range(self, row, col):
        return {"sheetId": self.mapping.sheet_id, "startRowIndex": row - 1, "endRowIndex": row,
                "startColumnIndex": col, "endColumnIndex": col + 1}

    def normalize(self):
        with LOCK:
            if not self.settings.allow_schema_maintenance:
                raise Problem(503, "maintenance_disabled", "Habilita el mantenimiento autorizado.")
            self.require_metadata()
            initial = self.read()
            pending = [(row.number, row.original) for row in initial.active if not row.item["id"]]
            current = self.read()
            if pending != [(row.number, row.original) for row in current.active if not row.item["id"]]:
                raise Problem(409, "manual_change", "El libro cambió durante la normalización.")
            identities = {number: str(uuid4()) for number, _ in pending}
            self.google.batch([req for number, identity in identities.items()
                               for req in self.write_values(number, {"BSM_ID": identity})])
            confirmed = self.read()
            if any(not confirmed.find(identity) for identity in identities.values()):
                raise Problem(409, "uncertain", "Revisa el resultado de la normalización en Sheets.")
            return {"assigned": len(pending)}

    def require_metadata(self):
        if not set(TECH) <= set(self.mapping.headers):
            raise blocked("Instala las columnas técnicas antes de habilitar escrituras.")
