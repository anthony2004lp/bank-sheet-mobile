import copy
import json
import multiprocessing
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from uuid import uuid4

import pytest

from app.config import Settings
from app.domain import DELETED_COL, INACTIVE_LABEL, STATUS_COL, Problem
from app.service import Ledger
from app.sheets import Mapping, OPERATIONS_HEADERS, Sheets

from conftest import IDENTITY, OPERATION, SyntheticGoogle, cell

FIELDS = dict(fecha="2026-02-04", tipo="Salida", categoria="Práctica", monto="0.10",
              descripcion="=literal")


class ProcessGoogle:
    def __init__(self, active_rows, operations_rows, arrivals, completed, batches, lock):
        self.active_rows = active_rows
        self.operations_rows = operations_rows
        self.arrivals = arrivals
        self.completed = completed
        self.batches = batches
        self.lock = lock

    def metadata(self):
        return {"properties": {"locale": "es_PE", "timeZone": "America/Lima"},
                "sheets": [{"properties": {"sheetId": ident, "title": title,
                                           "gridProperties": {"rowCount": 20, "columnCount": 16}}}
                           for ident, title in [(5, "Movimientos"), (6, "BSM_Papelera"),
                                                (7, "Dashboard"), (8, "BSM_Operaciones")]]}

    @staticmethod
    def grid(data):
        return [{"rowData": [{"values": copy.deepcopy(data.get(i, []))}
                             for i in range(1, max(data) + 1)]}]

    def grids(self, ranges):
        active = {int(row): json.loads(value) for row, value in self.active_rows.items()}
        operations = {row: json.loads(value)
                      for row, value in enumerate(self.operations_rows, 1)}
        return {"Movimientos": self.grid(active), "BSM_Papelera": self.grid({1: [cell("BSM_ARCHIVE_V1")]}),
                "BSM_Operaciones": self.grid(operations)}

    def batch(self, requests):
        self.arrivals.append(1)
        deadline = time.monotonic() + 10
        while len(self.arrivals) < 2 and time.monotonic() < deadline:
            time.sleep(0.01)
        if len(self.arrivals) < 2:
            raise RuntimeError("El segundo proceso no llegó al lote.")
        self.batches.append(json.dumps(requests))
        self.lock.acquire()
        try:
            for request in requests:
                if "appendCells" in request:
                    entry = request["appendCells"]
                    if entry["sheetId"] == 8:
                        self.operations_rows.append(json.dumps(entry["rows"][0]["values"]))
                elif "copyPaste" in request:
                    destination = request["copyPaste"]["destination"]
                    row = destination["startRowIndex"] + 1
                    col = destination["startColumnIndex"]
                    self._put(self.active_rows, row, col,
                              [{"userEnteredValue": {"formulaValue": "=D4"}}],
                              ["userEnteredValue"])
                else:
                    entry = request["updateCells"]
                    start = entry["start"]
                    if start["sheetId"] == 5:
                        self._put(self.active_rows, start["rowIndex"] + 1,
                                  start["columnIndex"], entry["rows"][0]["values"],
                                  entry["fields"].split(","))
        finally:
            self.lock.release()
        self.completed.append(1)
        deadline = time.monotonic() + 10
        while len(self.completed) < 2 and time.monotonic() < deadline:
            time.sleep(0.01)
        if len(self.completed) < 2:
            raise RuntimeError("El segundo proceso no completó el lote.")

    @staticmethod
    def _put(table, row, first, values, fields):
        target = json.loads(table.get(str(row), "[]"))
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
        table[str(row)] = json.dumps(target)


def send_create_process(settings, mapping, google, key, result_key, results):
    try:
        result = Ledger(Sheets(settings, google, mapping)).apply(
            "CREATE", key, OPERATION, changes=FIELDS)
        results[result_key] = json.dumps({"replay": result["replay"]})
    except Problem as exc:
        results[result_key] = json.dumps({"code": exc.code})


def configure_logical(repository):
    labels = [STATUS_COL, DELETED_COL, "Periodo"]
    repository.mapping = Mapping.model_validate(repository.mapping.model_dump() | {
        "logical_delete": True,
        "trash_approved": True,
        "headers": repository.mapping.headers + labels,
        "period_column": "Periodo",
        "type_aliases": {"Sueldo": "Entrada"},
    })
    source = repository.google.active
    source[1].extend(cell(label) for label in labels)
    source[3].extend([cell("ACTIVO"), {}, cell("2026-02")])
    repository.mapping.fingerprint = repository.read(verify=False).fingerprint
    return source


def operation_values(row):
    return [cell_value["userEnteredValue"]["stringValue"] for cell_value in row]


def test_old_delete_replay_after_restore_does_not_write(repository):
    configure_logical(repository)
    ledger = Ledger(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    deleted = ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    restored = ledger.apply("RESTORE", IDENTITY, str(uuid4()), revision)
    assert not deleted["replay"] and not restored["replay"]
    assert len(repository.google.batches) == 2
    assert len(repository.google.operations) == 3

    replay = ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    assert replay["replay"] is True
    assert replay["movimiento"]["estado"] == "papelera"
    assert replay["movimiento"] == deleted["movimiento"]
    assert len(repository.google.batches) == 2
    assert len(repository.google.operations) == 3
    assert repository.read().find(IDENTITY).item["estado"] == "activo"


def test_old_restore_replay_after_delete_does_not_write(repository):
    configure_logical(repository)
    ledger = Ledger(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    ledger.apply("DELETE", IDENTITY, str(uuid4()), revision)
    restore_op = str(uuid4())
    restored = ledger.apply("RESTORE", IDENTITY, restore_op, revision)
    deleted = ledger.apply("DELETE", IDENTITY, str(uuid4()), revision)
    assert len(repository.google.batches) == 3
    assert len(repository.google.operations) == 4

    replay = ledger.apply("RESTORE", IDENTITY, restore_op, revision)
    assert replay["replay"] is True
    assert replay["movimiento"]["estado"] == "activo"
    assert replay["movimiento"] == restored["movimiento"]
    assert len(repository.google.batches) == 3
    assert len(repository.google.operations) == 4
    assert repository.read().find(IDENTITY).item["estado"] == "papelera"
    assert repository.read().find(IDENTITY).item["deleted_at"] == deleted["movimiento"]["deleted_at"]


def test_old_pending_operation_without_log_is_reexecuted(repository):
    configure_logical(repository)
    ledger = Ledger(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    old_pending = str(uuid4())
    ledger.apply("DELETE", IDENTITY, old_pending, revision)
    del repository.google.operations[2]
    restore_op = str(uuid4())
    ledger.apply("RESTORE", IDENTITY, restore_op, revision)
    assert old_pending not in repository.read(operations=True).operations
    assert repository.read().find(IDENTITY).last_op.startswith(f"{restore_op}:")

    replay = ledger.apply("DELETE", IDENTITY, old_pending, revision)
    assert replay["replay"] is False
    assert repository.read().find(IDENTITY).item["estado"] == "papelera"
    assert len(repository.google.batches) == 3


def test_immediate_delete_repeat_and_log_relation(repository):
    configure_logical(repository)
    ledger = Ledger(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    deleted = ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    replay = ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    assert replay["replay"] is True
    assert replay["movimiento"] == deleted["movimiento"]
    assert len(repository.google.batches) == 1
    assert len(repository.google.operations) == 2

    row = operation_values(repository.google.operations[2])
    assert len(row) == len(OPERATIONS_HEADERS)
    assert row[0] == OPERATION
    assert row[1] == IDENTITY
    assert row[2] == "DELETE"
    assert len(row[3]) == 64
    assert row[4] == revision
    assert row[5] == deleted["revision"]
    assert row[6] == "papelera"
    assert json.loads(row[7]) == deleted["movimiento"]
    assert datetime.fromisoformat(row[8]).tzinfo is not None
    source = repository.google.active[3]
    assert source[repository.mapping.headers.index(STATUS_COL)]["effectiveValue"]["stringValue"] == INACTIVE_LABEL


def test_immediate_restore_repeat(repository):
    configure_logical(repository)
    ledger = Ledger(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    ledger.apply("DELETE", IDENTITY, str(uuid4()), revision)
    restore_op = str(uuid4())
    restored = ledger.apply("RESTORE", IDENTITY, restore_op, revision)
    replay = ledger.apply("RESTORE", IDENTITY, restore_op, revision)
    assert replay["replay"] is True
    assert replay["movimiento"] == restored["movimiento"]
    assert len(repository.google.batches) == 2
    assert len(repository.google.operations) == 3


def test_create_and_update_repeats_include_old_update(repository):
    key, create_op, first_update, second_update = (str(uuid4()) for _ in range(4))
    ledger = Ledger(repository)
    created = ledger.apply("CREATE", key, create_op, changes=FIELDS)
    assert ledger.apply("CREATE", key, create_op, changes=FIELDS)["replay"] is True
    assert len(repository.google.batches) == 1
    assert len(repository.google.operations) == 2

    updated = ledger.apply("UPDATE", key, first_update, created["revision"], {"monto": "20.00"})
    assert ledger.apply("UPDATE", key, first_update, created["revision"],
                        {"monto": "20.00"})["replay"] is True
    assert len(repository.google.batches) == 2
    assert len(repository.google.operations) == 3

    ledger.apply("UPDATE", key, second_update, updated["revision"], {"monto": "30.00"})
    replay = ledger.apply("UPDATE", key, first_update, created["revision"], {"monto": "20.00"})
    assert replay["replay"] is True
    assert replay["movimiento"]["monto"] == "20.00"
    assert len(repository.google.batches) == 3
    assert len(repository.google.operations) == 4
    assert repository.read().find(key).item["monto"] == "30.00"


def test_test_and_production_operation_logs_are_independent(repository):
    test_settings = Settings(
        _env_file=None,
        bsm_mode="test",
        sheet_name="",
        operations_sheet_name="",
        spreadsheet_id=repository.settings.spreadsheet_id,
        writes_enabled=True,
        allow_schema_maintenance=True,
    )
    test_google = SyntheticGoogle("BSM_Pruebas", "BSM_Operaciones_Pruebas")
    test_mapping = repository.mapping.model_copy(deep=True)
    test_repository = Sheets(
        test_settings,
        test_google,
        test_mapping,
    )
    test_mapping.fingerprint = test_repository.read(verify=False).fingerprint
    production_before = copy.deepcopy(repository.google.operations)

    key = str(uuid4())
    Ledger(test_repository).apply("CREATE", key, OPERATION, changes=FIELDS)

    assert test_repository.read(operations=True).operations[OPERATION].entity_id == key
    assert repository.google.operations == production_before
    assert repository.read(operations=True).operations == {}


def test_same_operation_id_with_different_content_is_rejected(repository):
    configure_logical(repository)
    ledger = Ledger(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    deleted = ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    assert len(repository.google.batches) == 1

    with pytest.raises(Problem) as error:
        ledger.apply("RESTORE", IDENTITY, OPERATION, revision)
    assert error.value.code == "operation_mismatch"
    with pytest.raises(Problem) as error:
        ledger.apply("DELETE", IDENTITY, OPERATION, "0" * 64)
    assert error.value.code == "operation_mismatch"
    with pytest.raises(Problem) as error:
        ledger.apply("DELETE", str(uuid4()), OPERATION, revision)
    assert error.value.code == "operation_reused"
    assert len(repository.google.batches) == 1
    assert len(repository.google.operations) == 2
    assert repository.read().find(IDENTITY).item == deleted["movimiento"]


def test_restart_simulated_keeps_persistent_operation_log(repository):
    configure_logical(repository)
    ledger = Ledger(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    restore_op = str(uuid4())
    ledger.apply("RESTORE", IDENTITY, restore_op, revision)

    restarted = Sheets(repository.settings, repository.google, repository.mapping)
    replay = Ledger(restarted).apply("DELETE", IDENTITY, OPERATION, revision)
    assert replay["replay"] is True
    assert len(repository.google.batches) == 2
    assert len(repository.google.operations) == 3
    assert restarted.read().find(IDENTITY).item["estado"] == "activo"
    assert (restarted.read(operations=True).operations or {}).keys() == {OPERATION, restore_op}


def test_concurrent_same_operation_is_serialized_by_process_lock(repository):
    key = str(uuid4())
    barrier = threading.Barrier(2)

    def send():
        barrier.wait()
        return Ledger(repository).apply("CREATE", key, OPERATION, changes=FIELDS)

    with ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(lambda _: send(), range(2)))
    assert sorted(result["replay"] for result in results) == [False, True]
    assert len(repository.google.batches) == 1
    assert len(repository.google.operations) == 2
    assert len(repository.read().active) == 2


def test_independent_processes_both_reach_same_operation_batch(repository):
    manager = multiprocessing.Manager()
    active_rows = manager.dict({
        str(row): json.dumps(values) for row, values in repository.google.active.items()
    })
    operations_rows = manager.list([
        json.dumps(repository.google.operations[1]),
    ])
    arrivals, completed, batches = manager.list(), manager.list(), manager.list()
    results = manager.dict()
    lock = manager.Lock()
    google = ProcessGoogle(active_rows, operations_rows, arrivals, completed, batches, lock)
    key = str(uuid4())
    context = multiprocessing.get_context("spawn")
    processes = [
        context.Process(target=send_create_process,
                       args=(repository.settings, repository.mapping, google, key,
                             str(index), results))
        for index in range(2)
    ]
    for process in processes:
        process.start()
    for process in processes:
        process.join(15)
    batch_count = len(batches)
    operation_count = len(operations_rows)
    result_codes = [json.loads(results[str(index)])["code"] for index in range(2)]
    manager.shutdown()

    assert all(process.exitcode == 0 for process in processes)
    assert batch_count == 2
    assert operation_count == 3
    assert sorted(result_codes) == ["uncertain", "uncertain"]


def test_timeout_after_apply_reconciles_without_new_batch(repository):
    configure_logical(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    original_batch = repository.google.batch
    calls = {"count": 0}

    def timeout_after_batch(requests):
        original_batch(requests)
        calls["count"] += 1
        if calls["count"] == 1:
            raise Problem(503, "google_unavailable", "Timeout sintético después de aplicar.")

    repository.google.batch = timeout_after_batch
    with pytest.raises(Problem) as error:
        Ledger(repository).apply("DELETE", IDENTITY, OPERATION, revision)
    assert error.value.code == "mutation_unconfirmed"
    assert repository.read().find(IDENTITY).item["estado"] == "papelera"
    assert len(repository.google.batches) == 1
    assert len(repository.google.operations) == 2

    replay = Ledger(repository).apply("DELETE", IDENTITY, OPERATION, revision, reconcile=True)
    assert replay["replay"] is True
    assert replay["movimiento"]["estado"] == "papelera"
    assert len(repository.google.batches) == 1
    assert len(repository.google.operations) == 2


def test_reconciliation_without_log_evidence_is_uncertain(repository):
    key = str(uuid4())

    def timeout_before_batch(requests):
        raise Problem(503, "google_unavailable", "Timeout sintético antes de aplicar.")

    repository.google.batch = timeout_before_batch
    with pytest.raises(Problem) as error:
        Ledger(repository).apply("CREATE", key, OPERATION, changes=FIELDS)
    assert error.value.code == "mutation_unconfirmed"
    assert repository.google.batches == []
    assert len(repository.google.operations) == 1

    with pytest.raises(Problem) as error:
        Ledger(repository).apply("CREATE", key, OPERATION, changes=FIELDS, reconcile=True)
    assert error.value.code == "uncertain"
    assert repository.google.batches == []
    assert repository.read().find(key) is None


def test_revision_and_state_conflicts_do_not_write_log(repository):
    configure_logical(repository)
    ledger = Ledger(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    with pytest.raises(Problem) as error:
        ledger.apply("DELETE", IDENTITY, str(uuid4()), "0" * 64)
    assert error.value.code == "revision_conflict"

    ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    with pytest.raises(Problem) as error:
        ledger.apply("DELETE", IDENTITY, str(uuid4()), revision)
    assert error.value.code == "state_conflict"

    restore_op = str(uuid4())
    ledger.apply("RESTORE", IDENTITY, restore_op, revision)
    with pytest.raises(Problem) as error:
        ledger.apply("RESTORE", IDENTITY, str(uuid4()), revision)
    assert error.value.code == "state_conflict"
    with pytest.raises(Problem) as error:
        ledger.apply("UPDATE", IDENTITY, str(uuid4()), "0" * 64, {"monto": "1.00"})
    assert error.value.code == "revision_conflict"
    assert len(repository.google.batches) == 2
    assert len(repository.google.operations) == 3


def test_missing_operations_sheet_blocks_writes_but_keeps_reads(repository):
    original_metadata = repository.google.metadata

    def metadata_without_operations():
        meta = original_metadata()
        return {**meta, "sheets": [sheet for sheet in meta["sheets"]
                                   if sheet["properties"]["title"] != "BSM_Operaciones"]}

    repository.google.metadata = metadata_without_operations
    repository.mapping.fingerprint = repository.read(verify=False).fingerprint
    assert repository.read().find(IDENTITY) is not None
    with pytest.raises(Problem) as error:
        Ledger(repository).apply("CREATE", str(uuid4()), OPERATION, changes=FIELDS)
    assert error.value.code == "operations_unprepared"
    assert repository.google.batches == []
    diagnosis = repository.diagnose()
    assert diagnosis["ok"] is False
    assert diagnosis["error_code"] == "google_sheet_missing"
    assert diagnosis["details"] == {"missing": ["operaciones"]}


def test_tampered_operations_header_blocks_book(repository):
    assert repository.read().find(IDENTITY) is not None
    repository.google.operations[1][0] = cell("BSM_OP_ID")
    with pytest.raises(Problem) as error:
        repository.read()
    assert error.value.code == "schema_unprepared"


def test_tampered_operation_result_is_rejected(repository):
    ledger = Ledger(repository)
    key = str(uuid4())
    ledger.apply("CREATE", key, OPERATION, changes=FIELDS)
    row = repository.google.operations[2]
    result = json.loads(row[7]["userEnteredValue"]["stringValue"])
    result["monto"] = "not-a-valid-amount"
    row[7]["userEnteredValue"]["stringValue"] = json.dumps(result)
    row[7]["effectiveValue"]["stringValue"] = json.dumps(result)

    with pytest.raises(Problem) as error:
        repository.read(operations=True)
    assert error.value.code == "schema_unprepared"


def test_duplicate_operation_id_fails_closed(repository):
    ledger = Ledger(repository)
    key = str(uuid4())
    ledger.apply("CREATE", key, OPERATION, changes=FIELDS)
    repository.google.operations[3] = copy.deepcopy(repository.google.operations[2])

    with pytest.raises(Problem) as error:
        repository.read(operations=True)
    assert error.value.code == "schema_unprepared"


def test_corrupt_operation_hash_is_rejected(repository):
    ledger = Ledger(repository)
    key = str(uuid4())
    ledger.apply("CREATE", key, OPERATION, changes=FIELDS)
    row = repository.google.operations[2]
    row[3]["userEnteredValue"]["stringValue"] = "0" * 64
    row[3]["effectiveValue"]["stringValue"] = "0" * 64

    with pytest.raises(Problem) as error:
        ledger.apply("CREATE", key, OPERATION, changes=FIELDS)
    assert error.value.code == "operation_mismatch"
    assert len(repository.google.batches) == 1


def test_inconsistent_action_state_is_rejected(repository):
    configure_logical(repository)
    ledger = Ledger(repository)
    revision = repository.read().find(IDENTITY).item["revision"]
    ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    row = repository.google.operations[2]
    row[6]["userEnteredValue"]["stringValue"] = "activo"
    row[6]["effectiveValue"]["stringValue"] = "activo"
    result = json.loads(row[7]["userEnteredValue"]["stringValue"])
    result["estado"] = "activo"
    row[7]["userEnteredValue"]["stringValue"] = json.dumps(result)
    row[7]["effectiveValue"]["stringValue"] = json.dumps(result)

    with pytest.raises(Problem) as error:
        ledger.apply("DELETE", IDENTITY, OPERATION, revision)
    assert error.value.code == "schema_unprepared"
    assert repository.read().find(IDENTITY).item["estado"] == "papelera"


def test_api_replays_old_delete_without_writing_after_restore(repository):
    from fastapi.testclient import TestClient
    from app.main import make_app

    configure_logical(repository)
    client = TestClient(make_app(repository.settings, repository))
    headers = {"X-API-Key": repository.settings.app_api_key.get_secret_value()}
    revision = repository.read().find(IDENTITY).item["revision"]
    delete_headers = {**headers, "If-Match": revision, "Idempotency-Key": OPERATION}
    first = client.delete(f"/api/v1/movimientos/{IDENTITY}", headers=delete_headers)
    assert first.status_code == 200
    assert first.json()["replay"] is False
    restore_op = str(uuid4())
    restored = client.post(f"/api/v1/papelera/{IDENTITY}/restaurar", headers=headers,
                           json={"operation_id": restore_op, "expected_revision": revision})
    assert restored.status_code == 200
    assert len(repository.google.batches) == 2

    replay = client.delete(f"/api/v1/movimientos/{IDENTITY}", headers=delete_headers)
    assert replay.status_code == 200
    body = replay.json()
    assert body["replay"] is True
    assert body["operation_id"] == OPERATION
    assert body["movimiento"]["estado"] == "papelera"
    assert len(repository.google.batches) == 2
    assert repository.read().find(IDENTITY).item["estado"] == "activo"

    mismatch = client.post(f"/api/v1/papelera/{IDENTITY}/restaurar", headers=headers,
                           json={"operation_id": OPERATION, "expected_revision": revision})
    assert mismatch.status_code == 409
    assert mismatch.json()["error"]["code"] == "operation_mismatch"
    assert len(repository.google.batches) == 2


def test_prepare_operations_log_plan_is_dry_and_requires_new_tab(repository):
    from scripts.prepare_operations_log import plan

    with pytest.raises(Problem) as error:
        plan(repository.google, repository.settings)
    assert error.value.code == "schema_unprepared"

    original_metadata = repository.google.metadata

    def without_operations():
        meta = original_metadata()
        return {**meta, "sheets": [sheet for sheet in meta["sheets"]
                                   if sheet["properties"]["title"] != "BSM_Operaciones"]}

    repository.google.metadata = without_operations
    approval, requests, sheet_id = plan(repository.google, repository.settings)
    assert len(approval) == 64
    assert sheet_id not in {5, 6, 7}
    assert requests[0]["addSheet"]["properties"]["title"] == "BSM_Operaciones"
    assert requests[0]["addSheet"]["properties"]["sheetId"] == sheet_id
    assert [cell["userEnteredValue"]["stringValue"]
            for cell in requests[1]["updateCells"]["rows"][0]["values"]] == list(OPERATIONS_HEADERS)
    assert repository.google.batches == []
