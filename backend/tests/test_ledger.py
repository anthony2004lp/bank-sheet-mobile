from copy import deepcopy
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient
from pydantic import ValidationError

from app.domain import Fields, Problem, summary
from app.main import make_app
from app.service import Ledger
from conftest import IDENTITY, OPERATION, cell

FIELDS = dict(fecha="2026-02-04", tipo="Salida", categoria="Práctica", monto="0.10",
              descripcion="=literal")


@pytest.mark.parametrize("value", ["0", "-1", "0.001", "NaN", "Infinity", 1.23])
def test_invalid_money(value):
    with pytest.raises(ValidationError):
        Fields.model_validate(FIELDS | {"monto": value})


def test_exact_summary():
    assert summary([FIELDS, FIELDS | {"monto": "0.20"}])["neto"] == "-0.30"


def test_insert_uses_template_and_literal_text(repository):
    key = str(uuid4())
    ledger = Ledger(repository)
    created = ledger.apply("CREATE", key, OPERATION, changes=FIELDS)
    assert created["movimiento"]["descripcion"] == "=literal"
    assert not created["replay"]
    assert ledger.apply("CREATE", key, OPERATION, changes=FIELDS)["replay"]
    requests = repository.google.batches[0]
    assert requests[0]["copyPaste"]["source"]["startRowIndex"] == 11
    assert any(req.get("updateCells", {}).get("rows") ==
               [{"values": [{"userEnteredValue": {"stringValue": "=literal"}}]}] for req in requests)


def test_edit_only_changes_mapped_cells_and_preserves_formulas(repository):
    before = deepcopy(repository.google.active[3])
    active_rows = len(repository.google.active)
    row = repository.read().find(IDENTITY)
    Ledger(repository).apply("UPDATE", IDENTITY, OPERATION, row.item["revision"], {"monto": "31.20"})
    after = repository.google.active[3]
    assert len(repository.google.active) == active_rows
    assert after[3]["userEnteredValue"]["numberValue"] == 31.2
    assert [after[c] for c in (0, 1, 2, 4, 5, 6, 7)] == [before[c] for c in (0, 1, 2, 4, 5, 6, 7)]
    assert after[repository.mapping.headers.index("BSM_ID")] == before[
        repository.mapping.headers.index("BSM_ID")]


def test_reconciliation_confirms_only_when_there_is_evidence(repository):
    key = str(uuid4())
    ledger = Ledger(repository)
    with pytest.raises(Problem) as error:
        ledger.apply("CREATE", key, OPERATION, changes=FIELDS, reconcile=True)
    assert error.value.code == "uncertain"
    assert repository.google.batches == []
    ledger.apply("CREATE", key, OPERATION, changes=FIELDS)
    assert ledger.apply("CREATE", key, OPERATION, changes=FIELDS, reconcile=True)["replay"]
    assert len(repository.google.batches) == 1


def test_trash_and_restore_preserve_identity(repository):
    previous = repository.read().find(IDENTITY).item
    revision = previous["revision"]
    ledger = Ledger(repository)
    ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    assert ledger.apply("DELETE", IDENTITY, OPERATION, revision)["replay"]
    assert len(repository.google.batches) == 1
    assert repository.read().active == []
    ledger.apply("RESTORE", IDENTITY, str(uuid4()), revision)
    assert len(repository.read().trash) == 0
    assert repository.read().find(IDENTITY).item["revision"] == revision
    assert repository.google.active[3][5]["userEnteredValue"]["formulaValue"] == "=D3"
    assert repository.google.active[3][6]["userEnteredValue"]["stringValue"] == "Datos externos"


def test_external_edit_and_reorder(repository):
    revision = repository.read().find(IDENTITY).item["revision"]
    repository.google.active[8] = repository.google.active.pop(3)
    assert repository.read().find(IDENTITY).item["revision"] == revision
    repository.google.active[8][3] = cell(5.15)
    with pytest.raises(Problem, match=""):
        Ledger(repository).apply("DELETE", IDENTITY, OPERATION, revision)
    assert not repository.google.batches
    repository.google.active.pop(8)
    assert repository.read().snapshot()["movimientos"] == []


def test_invalid_schema_and_normalization(repository):
    repository.google.active[3][7] = {}
    assert not repository.read().active[0].item["editable"]
    assert repository.normalize() == {"assigned": 1}
    assert repository.normalize() == {"assigned": 0}
    repository.google.active[9] = deepcopy(repository.google.active[3])
    with pytest.raises(Problem) as error:
        repository.read()
    assert error.value.code == "schema_unprepared"
    assert error.value.details == {"rows": [3, 9]}


def test_api_security_listing_and_patch(repository):
    client = TestClient(make_app(repository.settings, repository))
    headers = {"X-API-Key": repository.settings.app_api_key.get_secret_value()}
    assert client.get("/health").status_code == 200
    assert client.get("/api/v1/status").status_code == 401
    assert client.get("/api/v1/status", headers={"X-API-Key": "bad"}).status_code == 401
    listing = client.get("/api/v1/movimientos?tipo=Entrada&limit=1", headers=headers).json()
    assert listing["items"][0]["id"] == IDENTITY
    assert client.get("/api/v1/movimientos?tipo=Salida", headers=headers).json()["total_count"] == 0
    data = {"operation_id": OPERATION, "expected_revision": listing["items"][0]["revision"], "monto": "25.25"}
    response = client.patch(f"/api/v1/movimientos/{IDENTITY}", json=data, headers=headers)
    assert response.status_code == 200
    assert response.json()["movimiento"]["monto"] == "25.25"
    assert client.get("/api/v1/resumen", headers=headers).json()["balance_total"] == "25.25"
