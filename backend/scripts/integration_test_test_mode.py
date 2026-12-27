"""Run real, synthetic integration checks exclusively against BSM test tabs."""
import json
from datetime import date
from uuid import uuid4

from fastapi.testclient import TestClient

from app.config import Settings
from app.domain import Problem
from app.main import make_app
from app.sheets import Google, Sheets, blocked, cells, quoted, raw

TEST_MOVEMENTS = "BSM_Pruebas"
TEST_OPERATIONS = "BSM_Operaciones_Pruebas"
PRODUCTION_MOVEMENTS = "Movimientos"
PRODUCTION_OPERATIONS = "BSM_Operaciones"
PREFIX = "BSM_TEST_"
CLEANUP = {}


def require(condition, message):
    if not condition:
        raise blocked(message)


def api_call(client, method, path, headers, **kwargs):
    response = getattr(client, method)(path, headers=headers, **kwargs)
    if response.status_code >= 400:
        raise blocked(
            "La solicitud de integración rechazó el resultado.",
            {"status": response.status_code, "path": path, "body": response.json()},
        )
    return response


def production_has_synthetic(google, mapping):
    end = f"{chr(65 + len(mapping.headers) - 1)}"
    grid = cells(google.grids([
        f"{quoted(PRODUCTION_MOVEMENTS)}A{mapping.header_row}:{end}{mapping.last_row}",
   ])[PRODUCTION_MOVEMENTS])
    description_col = mapping.headers.index("Descripción")
    return any(
        isinstance(raw(columns.get(description_col, {})), str)
        and raw(columns.get(description_col, {})).startswith(PREFIX)
        for columns in grid.values()
    )


def cleanup_on_failure():
    state = CLEANUP
    if not state.get("active") or state.get("client") is None:
        return None
    response = state["client"].delete(
        f"/api/v1/movimientos/{state['identity']}",
        headers=state["headers"] | {
            "If-Match": state["revision"],
            "Idempotency-Key": state["cleanup_operation"],
        },
    )
    if response.status_code >= 400:
        return {"status": response.status_code, "body": response.json()}
    state["active"] = False
    return {"status": response.status_code, "state": "papelera"}


def main():
    settings = Settings()
    require(settings.bsm_mode == "test", "La integración requiere BSM_MODE=test.")
    require(settings.sheet_name == TEST_MOVEMENTS, "La hoja de movimientos no es la de prueba.")
    require(settings.operations_sheet_name == TEST_OPERATIONS,
            "El registro de operaciones no es el de prueba.")
    require(settings.writes_enabled, "Habilita WRITES_ENABLED solo en el proceso local de prueba.")
    require(not settings.allow_schema_maintenance,
            "La integración no debe habilitar mantenimiento de esquema.")
    require(settings.spreadsheet_id, "Falta SPREADSHEET_ID.")
    require(settings.app_api_key, "Falta APP_API_KEY.")
    google = Google(settings, readonly=True)
    meta = google.metadata()
    titles = {entry["properties"]["title"] for entry in meta["sheets"]}
    require(TEST_MOVEMENTS in titles and TEST_OPERATIONS in titles,
            "No están preparadas las pestañas de prueba.")
    require(PRODUCTION_MOVEMENTS in titles,
            "No se encontró Movimientos para comprobar que no fue alterada.")
    repository = Sheets(settings)
    mapping = repository.mapping
    initial = repository.read(operations=True)
    require(initial.operations_id is not None and initial.operations is not None,
            "El registro de prueba no está preparado.")
    headers = {"X-API-Key": settings.app_api_key.get_secret_value(),
               "X-BSM-Book": settings.book_scope}
    client = TestClient(make_app(settings))
    status = api_call(client, "get", "/api/v1/status", headers).json()
    require(status["bsm_mode"] == "test" and status["book_scope"] == settings.book_scope,
            "El backend no confirmó el modo test.")
    catalog = api_call(client, "get", "/api/v1/catalogos", headers).json()
    category = catalog["items"][0]["categoria"]
    identity = str(uuid4())
    create_operation = str(uuid4())
    edit_operation = str(uuid4())
    delete_operation = str(uuid4())
    restore_operation = str(uuid4())
    cleanup_operation = str(uuid4())
    marker = f"{PREFIX}{identity}"
    payload = {
        "id": identity,
        "operation_id": create_operation,
        "fecha": date.today().isoformat(),
        "tipo": "Salida",
        "categoria": category,
        "monto": "12.34",
        "descripcion": marker,
    }
    created = api_call(client, "post", "/api/v1/movimientos", headers, json=payload).json()
    revision = created["revision"]
    CLEANUP.update({
        "active": True,
        "client": client,
        "headers": headers,
        "identity": identity,
        "revision": revision,
        "cleanup_operation": cleanup_operation,
    })
    require(created["movimiento"]["descripcion"] == marker,
            "El movimiento sintético no fue insertado.")
    fetched = api_call(client, "get", f"/api/v1/movimientos/{identity}", headers).json()
    require(fetched["monto"] == "12.34", "La lectura inicial no coincide.")
    edited = api_call(
        client,
        "patch",
        f"/api/v1/movimientos/{identity}",
        headers,
        json={
            "operation_id": edit_operation,
            "expected_revision": revision,
            "monto": "23.45",
        },
    ).json()
    revision = edited["revision"]
    CLEANUP["revision"] = revision
    require(edited["movimiento"]["monto"] == "23.45", "La edición no fue aplicada.")
    fetched = api_call(client, "get", f"/api/v1/movimientos/{identity}", headers).json()
    require(fetched["monto"] == "23.45", "La lectura editada no coincide.")
    deleted = api_call(
        client,
        "delete",
        f"/api/v1/movimientos/{identity}",
        headers | {"If-Match": revision, "Idempotency-Key": delete_operation},
    ).json()
    revision = deleted["revision"]
    CLEANUP["active"] = False
    require(deleted["movimiento"]["estado"] == "papelera", "La baja lógica no fue aplicada.")
    trash = api_call(client, "get", "/api/v1/papelera", headers).json()
    require(any(item["id"] == identity for item in trash["items"]),
            "El movimiento no apareció en la papelera.")
    restored = api_call(
        client,
        "post",
        f"/api/v1/papelera/{identity}/restaurar",
        headers,
        json={"operation_id": restore_operation, "expected_revision": revision},
    ).json()
    revision = restored["revision"]
    CLEANUP.update({"active": True, "revision": revision})
    require(restored["movimiento"]["estado"] == "activo", "La restauración no fue aplicada.")
    replay = api_call(client, "post", "/api/v1/movimientos", headers, json=payload)
    require(replay.status_code == 200 and replay.json()["replay"] is True,
            "La repetición idempotente no fue confirmada.")
    mismatch = client.post(
        "/api/v1/movimientos",
        headers=headers,
        json=payload | {"monto": "99.99"},
    )
    require(mismatch.status_code == 409 and mismatch.json()["error"]["code"] == "operation_mismatch",
            "La reutilización con contenido distinto no fue rechazada.")
    cleanup = api_call(
        client,
        "delete",
        f"/api/v1/movimientos/{identity}",
        headers | {"If-Match": revision, "Idempotency-Key": cleanup_operation},
    ).json()
    CLEANUP["active"] = False
    require(cleanup["movimiento"]["estado"] == "papelera",
            "La limpieza sintética no fue aplicada.")
    after = repository.read(operations=True)
    require(after.operations is not None and create_operation in after.operations,
            "El registro de prueba no contiene la operación.")
    current_meta = google.metadata()
    current_titles = {entry["properties"]["title"] for entry in current_meta["sheets"]}
    require(PRODUCTION_OPERATIONS not in current_titles,
            "BSM_Operaciones apareció durante la integración.")
    require(not production_has_synthetic(google, mapping),
            "Se encontró un registro sintético en Movimientos.")
    return {
        "spreadsheet_id": settings.spreadsheet_id,
        "bsm_mode": settings.bsm_mode,
        "movement_sheet": TEST_MOVEMENTS,
        "operations_sheet": TEST_OPERATIONS,
        "identity": identity,
        "create_operation": create_operation,
        "edit_operation": edit_operation,
        "delete_operation": delete_operation,
        "restore_operation": restore_operation,
        "cleanup_operation": cleanup_operation,
        "created": True,
        "edited": True,
        "deleted": True,
        "restored": True,
        "idempotent_replay": True,
        "different_payload_rejected": True,
        "production_movement_clean": True,
        "production_operations_unchanged": True,
        "cleanup_state": "papelera",
    }


if __name__ == "__main__":
    try:
        print(json.dumps(main(), ensure_ascii=False, indent=2))
    except Problem as exc:
        cleanup_result = cleanup_on_failure()
        print(json.dumps({"error": exc.code, "message": exc.message, "details": exc.details,
                          "cleanup": cleanup_result}, ensure_ascii=False))
        raise SystemExit(1) from None
    except (OSError, ValueError, KeyError):
        cleanup_result = cleanup_on_failure()
        print(json.dumps({"error": "integration_failed",
                          "message": "La integración real fue abortada.",
                          "cleanup": cleanup_result},
                         ensure_ascii=False))
        raise SystemExit(1) from None
