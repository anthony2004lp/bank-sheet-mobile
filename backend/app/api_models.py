from typing import Literal

from pydantic import BaseModel, UUID4

from .domain import Kind


class MovementResponse(BaseModel):
    id: UUID4 | None
    fecha: str | None
    periodo: str | None = None
    tipo: Kind
    categoria: str
    monto: str
    descripcion: str
    revision: str
    created_at: str | None
    updated_at: str | None
    deleted_at: str | None = None
    estado: Literal["activo", "papelera"]
    editable: bool
    local_key: str | None = None


class CatalogEntry(BaseModel):
    categoria: str
    tipo: Kind | None


class CatalogResponse(BaseModel):
    items: list[CatalogEntry]
    version: str
    allow_free: bool


class PageResponse(BaseModel):
    items: list[MovementResponse]
    total_count: int
    next_offset: int | None


class MovementPage(PageResponse):
    offset: int
    totals_scope: Literal["filtered"]


class MutationResponse(BaseModel):
    ok: Literal[True]
    operation_id: UUID4
    movimiento: MovementResponse
    revision: str
    replay: bool


class SnapshotWarning(BaseModel):
    code: str
    count: int


class SnapshotResponse(BaseModel):
    complete: Literal[True]
    snapshot_id: str
    fetched_at: str
    schema_version: str
    book_scope: str
    movimientos: list[MovementResponse]
    papelera: list[MovementResponse]
    catalogos: CatalogResponse
    warnings: list[SnapshotWarning]


class StatusResponse(BaseModel):
    ready: bool
    schema_version: str
    book_scope: str
    bsm_mode: Literal["test", "production"]
    writes_enabled: bool
    maintenance_enabled: bool
    max_description: int
    max_sync_attempts: int
    max_sync_backoff_seconds: int


class CategoryTotal(BaseModel):
    tipo: Kind
    categoria: str
    monto: str


class SummaryResponse(BaseModel):
    entradas: str
    salidas: str
    neto: str
    cantidad: int
    meses: dict[str, dict[Kind, str]]
    categorias: list[CategoryTotal]
    balance_total: str
    scope: Literal["confirmed"]
