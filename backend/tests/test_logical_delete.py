from uuid import uuid4

from app.domain import DELETED_COL, INACTIVE_LABEL, STATUS_COL, summary
from app.service import Ledger
from app.sheets import Mapping
from scripts.prepare_logical_copy import add_status

from conftest import IDENTITY, OPERATION, cell


def configure_logical(repository):
    labels = [STATUS_COL, DELETED_COL, "Periodo"]
    repository.mapping = Mapping.model_validate(repository.mapping.model_dump() | {
        "logical_delete": True,
        "headers": repository.mapping.headers + labels,
        "period_column": "Periodo",
        "type_aliases": {"Sueldo": "Entrada"},
    })
    source = repository.google.active
    source[1].extend(cell(label) for label in labels)
    source[3].extend([cell("ACTIVO"), {}, cell("2026-02")])
    repository.mapping.fingerprint = repository.read(verify=False).fingerprint
    return source


def test_desactivate_in_place_excludes_amount_and_preserves_edit_time(repository):
    source = configure_logical(repository)
    ledger = Ledger(repository)
    initial = repository.read().find(IDENTITY)
    edited = ledger.apply("UPDATE", IDENTITY, OPERATION, initial.item["revision"], {"monto": "23.17"})
    result = ledger.apply("DELETE", IDENTITY, str(uuid4()), edited["revision"])
    assert result["movimiento"]["deleted_at"]
    assert result["movimiento"]["updated_at"] == edited["movimiento"]["updated_at"]
    assert source[3][11]["effectiveValue"]["stringValue"] == INACTIVE_LABEL
    assert source[3][3]["effectiveValue"]["numberValue"] == 23.17
    assert repository.read().trash[0].number == 3
    assert summary([row.item for row in repository.read().active])["cantidad"] == 0
    assert len(repository.google.archive) == 1
    restored = ledger.apply("RESTORE", IDENTITY, str(uuid4()), result["revision"])
    assert restored["movimiento"]["estado"] == "activo"
    assert restored["movimiento"]["deleted_at"] == result["movimiento"]["deleted_at"]


def test_undated_row_keeps_business_period_and_raw_income_label(repository):
    source = configure_logical(repository)
    source[3][0] = cell("Sueldo")
    source[3][2] = {}
    initial = repository.read().find(IDENTITY).item
    assert initial["fecha"] is None and initial["periodo"] == "2026-02"
    assert summary([initial])["meses"]["2026-02"]["Entrada"] == "12.25"
    changed = Ledger(repository).apply("UPDATE", IDENTITY, OPERATION, initial["revision"], {"monto": "14.13"})
    assert changed["movimiento"]["fecha"] is None and source[3][2] == {}
    assert source[3][0]["effectiveValue"]["stringValue"] == "Sueldo"


def test_formula_rewrite_keeps_range_and_takes_existing_arguments_and_suffix():
    assert add_status('=COUNTIFS(Movimientos!D5:D1500,"Salida")&" registros"', "Movimientos!") == (
        '=COUNTIFS(Movimientos!D5:D1500,"Salida",Movimientos!$P$5:$P$1500,"<>INACTIVO")&" registros"')
    assert add_status('=COUNTA($G$5:$G$1500)&" registros"') == (
        '=COUNTIFS($G$5:$G$1500,"<>",$P$5:$P$1500,"<>INACTIVO")&" registros"')
