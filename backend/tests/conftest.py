import copy

import pytest

from app.config import Settings
from app.sheets import OPERATIONS_HEADERS, Mapping, Sheets, typed

IDENTITY = "2ba77807-e8db-4cf3-8a62-16e55fa88b50"
OPERATION = "8c5fb753-f416-4f81-9d31-e834bf341a06"


def cell(value):
    typed_cell = typed(value)
    if typed_cell:
        typed_cell["effectiveValue"] = dict(typed_cell["userEnteredValue"])
    return typed_cell


class SyntheticGoogle:
    def __init__(self, movement_title="Movimientos",
                 operations_title="BSM_Operaciones"):
        self.movement_title = movement_title
        self.operations_title = operations_title
        self.headers = ["Clase", "Concepto", "Fecha", "Importe", "Rubro", "Impacto", "Nota",
                        "BSM_ID", "BSM_CREATED_AT", "BSM_UPDATED_AT", "BSM_LAST_OP"]
        self.active = {1: [cell(value) for value in self.headers],
                       3: [cell("Entrada"), cell("Ejemplo"), cell("2026-02-03"), cell(12.25),
                           cell("Práctica"), {"userEnteredValue": {"formulaValue": "=D3"}},
                           cell("Datos externos"), cell(IDENTITY), {}, {}, {}],
                       12: [{}, {}, {}, {}, {}, {"userEnteredValue": {"formulaValue": "=D12"}}]}
        self.archive = {1: [cell("BSM_ARCHIVE_V1")]}
        self.operations = {1: [cell(header) for header in OPERATIONS_HEADERS]}
        self.batches = []
        self.sheet_id = 5

    def metadata(self):
        return {"properties": {"locale": "es_PE", "timeZone": "America/Lima"},
                "sheets": [{"properties": {"sheetId": ident, "title": title,
                                           "gridProperties": {"rowCount": 20, "columnCount": 16}}}
                           for ident, title in [(5, self.movement_title), (6, "BSM_Papelera"),
                                                (7, "Dashboard"), (8, self.operations_title)]]}

    @staticmethod
    def grid(data):
        return [{"rowData": [{"values": copy.deepcopy(data.get(i, []))}
                             for i in range(1, max(data) + 1)]}]

    def grids(self, ranges):
        return {self.movement_title: self.grid(self.active),
                "BSM_Papelera": self.grid(self.archive),
                self.operations_title: self.grid(self.operations)}

    def batch(self, requests):
        self.batches.append(copy.deepcopy(requests))
        for request in requests:
            if "appendCells" in request:
                entry = request["appendCells"]
                table = self.operations if entry["sheetId"] == 8 else self.archive
                self._put(table, max(table) + 1, 0, entry["rows"][0]["values"], ["userEnteredValue"])
            elif "copyPaste" in request:
                destination = request["copyPaste"]["destination"]
                self._put(self.active, destination["startRowIndex"] + 1, destination["startColumnIndex"],
                          [{"userEnteredValue": {"formulaValue": "=D4"}}], ["userEnteredValue"])
            else:
                entry = request["updateCells"]
                start = entry["start"]
                if start["sheetId"] == self.sheet_id:
                    table = self.active
                elif start["sheetId"] == 6:
                    table = self.archive
                else:
                    table = self.operations
                self._put(table, start["rowIndex"] + 1, start["columnIndex"],
                          entry["rows"][0]["values"], entry["fields"].split(","))

    @staticmethod
    def _put(table, row, first, values, fields):
        target = table.setdefault(row, [])
        while len(target) < first + len(values):
            target.append({})
        for index, value in enumerate(values, first):
            for field in fields:
                target[index].pop(field, None)
                if field in value:
                    target[index][field] = copy.deepcopy(value[field])
            target[index].pop("effectiveValue", None)
            entered = target[index].get("userEnteredValue", {})
            if entered and "formulaValue" not in entered:
                target[index]["effectiveValue"] = copy.deepcopy(entered)


@pytest.fixture
def repository():
    settings = Settings(_env_file=None, spreadsheet_id="fixture-booksheet",
                        app_api_key="synthetic-test-credential-with-32-bytes",
                        writes_enabled=True, allow_schema_maintenance=True)
    google = SyntheticGoogle()
    mapping = Mapping(sheet_id=5, header_row=1, first_row=3, last_row=10,
                      headers=google.headers, date_storage="iso", allow_free_category=True,
                      formula_columns=["Impacto"], template_row=12, trash_approved=True,
                      fields={"fecha": "Fecha", "tipo": "Clase", "categoria": "Rubro",
                              "monto": "Importe", "descripcion": "Concepto"})
    repo = Sheets(settings, google, mapping)
    mapping.fingerprint = repo.read(verify=False).fingerprint
    return repo
