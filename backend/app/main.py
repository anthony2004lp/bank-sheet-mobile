import json
from datetime import date
from pathlib import Path
from typing import Annotated

from fastapi import APIRouter, Depends, FastAPI, Header, Query, Request, Response, Security
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.security import APIKeyHeader
from pydantic import UUID4
from starlette.exceptions import HTTPException

from .api_models import (CatalogResponse, MovementPage, MovementResponse, MutationResponse,
                         PageResponse, SnapshotResponse, StatusResponse, SummaryResponse)
from .config import Settings
from .domain import FIELDS, REVISION, Create, Kind, Patch, Problem, Version, select, summary
from .security import error_response, install_security
from .service import Ledger
from .sheets import LOCK, Sheets, clean_setting, google_credential_source


def make_app(settings=None, repository=None):
    settings = settings or Settings()
    scope = settings.book_scope
    debug_docs = settings.app_env == "development"
    app = FastAPI(title="BankSheetMobile", version="1.0.0",
                  docs_url="/docs" if debug_docs else None,
                  redoc_url=None, openapi_url="/openapi.json" if debug_docs else None,
                  swagger_ui_parameters={"persistAuthorization": False})
    install_security(app, settings)
    if settings.cors_origins and "*" not in settings.cors_origins:
        app.add_middleware(CORSMiddleware, allow_origins=settings.cors_origins,
                           allow_methods=["GET", "POST", "PATCH", "DELETE"],
                           allow_headers=["X-API-Key", "X-BSM-Book", "X-BSM-Reconcile",
                                          "If-Match", "Idempotency-Key", "Content-Type"])

    def repo():
        nonlocal repository
        with LOCK:
            if repository is None:
                repository = Sheets(settings)
            return repository

    def state():
        with LOCK:
            return repo().read()

    @app.exception_handler(Problem)
    async def problem_handler(request, problem):
        return error_response(request, problem)

    @app.exception_handler(RequestValidationError)
    async def invalid(request, exc):
        return error_response(request, Problem(422, "invalid_request", "Revisa los datos enviados."))

    @app.exception_handler(HTTPException)
    async def http_error(request, exc):
        return error_response(request, Problem(exc.status_code, "http_error", "Ruta u operación no disponible."))

    @app.get("/health")
    def health():
        return {"ok": True}

    def check_book(x_bsm_book: Annotated[str | None, Header(max_length=64)] = None):
        if x_bsm_book is not None and x_bsm_book != scope:
            raise Problem(409, "different_book", "El servidor no apunta al libro esperado.")

    router = APIRouter(prefix="/api/v1", dependencies=[
        Security(APIKeyHeader(name="X-API-Key", auto_error=False)), Depends(check_book)])

    @router.get("/diagnostico")
    def diagnostico():
        secret = settings.app_api_key.get_secret_value() if settings.app_api_key else ""
        configuration = {
            "api_key_configured": len(secret) >= 32,
            "spreadsheet_id_configured": bool(clean_setting(settings.spreadsheet_id)),
            "google_credentials_source": google_credential_source(settings),
            "mapping_file_present": Path(settings.sheet_mapping_path).is_file(),
            "writes_enabled": settings.writes_enabled,
            "maintenance_enabled": settings.allow_schema_maintenance,
            "environment": settings.app_env,
            "bsm_mode": settings.bsm_mode,
        }
        result = {
            "ok": False,
            "configuration": configuration,
            "google": {
                "authenticated": None,
                "spreadsheet_accessible": None,
                "sheets": None,
                "formula_sheets_present": None,
                "structure_ready": None,
            },
            "error": None,
        }
        try:
            checks = repo().diagnose()
        except Problem as exc:
            result["error"] = {"code": exc.code, "message": exc.message, "details": exc.details}
            return result
        except Exception:
            result["error"] = {"code": "internal",
                               "message": "No se pudo completar el diagnóstico del servidor."}
            return result
        configuration["mapping_configured"] = True
        result["google"] = checks["checks"]
        if checks["ok"]:
            result["ok"] = True
        else:
            error = {"code": checks["error_code"], "message": checks["error_message"]}
            if checks.get("details") is not None:
                error["details"] = checks["details"]
            result["error"] = error
        return result

    @router.get("/status", response_model=StatusResponse)
    def status():
        current = state()
        return {"ready": True, "schema_version": current.fingerprint,
                "book_scope": scope,
                "bsm_mode": settings.bsm_mode,
                "writes_enabled": settings.writes_enabled,
                "maintenance_enabled": settings.allow_schema_maintenance,
                "max_description": settings.max_description,
                "max_sync_attempts": settings.max_sync_attempts,
                "max_sync_backoff_seconds": settings.max_sync_backoff_seconds}

    @router.get("/catalogos", response_model=CatalogResponse)
    def catalog():
        return state().catalog

    @router.get("/sync/snapshot", response_model=SnapshotResponse)
    def snapshot():
        payload = json.dumps(state().snapshot() | {"book_scope": scope},
                             ensure_ascii=False, separators=(",", ":")).encode()
        if len(payload) > settings.max_response_bytes:
            raise Problem(503, "snapshot_limit", "La foto completa supera el límite configurado.")
        return Response(payload, media_type="application/json")

    @router.get("/movimientos", response_model=MovementPage)
    def listing(fecha_desde: date | None = None, fecha_hasta: date | None = None,
                tipo: Kind | None = None, categoria: Annotated[str | None, Query(max_length=160)] = None,
                q: Annotated[str | None, Query(max_length=250)] = None,
                limit: Annotated[int, Query(ge=1, le=200)] = 50,
                offset: Annotated[int, Query(ge=0)] = 0):
        items = select([row.item for row in state().active], fecha_desde, fecha_hasta, tipo, categoria, q)
        return {"items": items[offset:offset + limit], "total_count": len(items),
                "offset": offset, "next_offset": offset + limit if offset + limit < len(items) else None,
                "totals_scope": "filtered"}

    @router.get("/movimientos/{identity}", response_model=MovementResponse)
    def detail(identity: UUID4):
        row = state().find(str(identity))
        if row is None or row.item["estado"] != "activo":
            raise Problem(404, "not_found", "El movimiento activo no existe.")
        return row.item

    @router.post("/movimientos", status_code=201, response_model=MutationResponse,
                 responses={200: {"description": "Repetición", "model": MutationResponse}})
    def create(data: Create, response: Response, x_bsm_reconcile: Annotated[bool, Header()] = False):
        result = Ledger(repo()).apply("CREATE", str(data.id), str(data.operation_id),
                                      changes=data.model_dump(mode="json", include=set(FIELDS)),
                                      reconcile=x_bsm_reconcile)
        if result["replay"]:
            response.status_code = 200
        return result

    @router.patch("/movimientos/{identity}", response_model=MutationResponse)
    def edit(identity: UUID4, data: Patch, x_bsm_reconcile: Annotated[bool, Header()] = False):
        changes = data.model_dump(mode="json", include=set(FIELDS), exclude_unset=True)
        return Ledger(repo()).apply("UPDATE", str(identity), str(data.operation_id),
                                    data.expected_revision, changes, reconcile=x_bsm_reconcile)

    @router.delete("/movimientos/{identity}", response_model=MutationResponse)
    def delete(identity: UUID4, if_match: Annotated[str, Header(pattern=REVISION)],
               idempotency_key: Annotated[UUID4, Header()],
               x_bsm_reconcile: Annotated[bool, Header()] = False):
        return Ledger(repo()).apply("DELETE", str(identity), str(idempotency_key), if_match,
                                    reconcile=x_bsm_reconcile)

    @router.get("/papelera", response_model=PageResponse)
    def trash(limit: Annotated[int, Query(ge=1, le=200)] = 50,
              offset: Annotated[int, Query(ge=0)] = 0):
        items = select([row.item for row in state().trash])
        return {"items": items[offset:offset + limit], "total_count": len(items),
                "next_offset": offset + limit if offset + limit < len(items) else None}

    @router.post("/papelera/{identity}/restaurar", response_model=MutationResponse)
    def restore(identity: UUID4, data: Version, x_bsm_reconcile: Annotated[bool, Header()] = False):
        return Ledger(repo()).apply("RESTORE", str(identity), str(data.operation_id), data.expected_revision,
                                    reconcile=x_bsm_reconcile)

    @router.get("/resumen", response_model=SummaryResponse)
    def report(fecha_desde: date | None = None, fecha_hasta: date | None = None):
        items = [row.item for row in state().active]
        result = summary(select(items, fecha_desde, fecha_hasta))
        return dict(result, balance_total=summary(items)["neto"], scope="confirmed")

    @router.post("/sync/normalizar-ids")
    def normalize():
        return repo().normalize()

    app.include_router(router)
    return app


app = make_app()
