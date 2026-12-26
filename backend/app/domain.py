import hashlib
import json
import re
from datetime import date, datetime, timezone
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, UUID4, field_validator

Kind = Literal["Entrada", "Salida"]
FIELDS = ("fecha", "tipo", "categoria", "monto", "descripcion")
TECH = ("BSM_ID", "BSM_CREATED_AT", "BSM_UPDATED_AT", "BSM_LAST_OP")
STATUS_COL = "BSM_ESTADO"
DELETED_COL = "BSM_DELETED_AT"
LOGICAL_TECH = (STATUS_COL, DELETED_COL)
ACTIVE_LABEL = "ACTIVO"
INACTIVE_LABEL = "INACTIVO"
REVISION = r"^[0-9a-f]{64}$"


class Problem(Exception):
    def __init__(self, status, code, message, details=None, retry=None):
        self.status, self.code, self.message = status, code, message
        self.details, self.retry = details, retry


def now():
    return datetime.now(timezone.utc).isoformat()


def digest(value):
    raw = json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":"))
    return hashlib.sha256(raw.encode()).hexdigest()


class Input(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class Fields(Input):
    fecha: date
    tipo: Kind
    categoria: str = Field(min_length=1, max_length=160)
    monto: str
    descripcion: str = Field("", max_length=2000)

    @field_validator("fecha", mode="before")
    @classmethod
    def iso_date(cls, value):
        if not isinstance(value, date) and (
            not isinstance(value, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", value)
        ):
            raise ValueError("Fecha ISO requerida")
        return value

    @field_validator("monto")
    @classmethod
    def amount(cls, value):
        if not re.fullmatch(r"[0-9]{1,10}(?:\.[0-9]{1,2})?", value) or Decimal(value) <= 0:
            raise ValueError("Importe inválido")
        return format(Decimal(value), ".2f")


class Create(Fields):
    id: UUID4
    operation_id: UUID4


class HistoricalFields(Fields):
    fecha: date | None

    @field_validator("fecha", mode="before")
    @classmethod
    def iso_date(cls, value):
        return None if value is None else Fields.iso_date(value)


class Version(Input):
    operation_id: UUID4
    expected_revision: str = Field(pattern=REVISION)


class Patch(Version):
    fecha: date | None = None
    tipo: Kind | None = None
    categoria: str | None = None
    monto: str | None = None
    descripcion: str | None = None

    @field_validator("fecha", mode="before")
    @classmethod
    def valid_date(cls, value):
        return Fields.iso_date(value)

    @field_validator("monto")
    @classmethod
    def valid_amount(cls, value):
        if value is None:
            raise ValueError("Importe requerido")
        return Fields.amount(value)


def movement(identity, fields, state="activo", created=None, updated=None, deleted=None, period=None):
    data = fields.model_dump(mode="json")
    revision = digest([identity, data] if period is None else [identity, data, period])
    if period is not None:
        data["periodo"] = period
    if deleted is not None:
        data["deleted_at"] = deleted
    return dict(data, id=identity, revision=revision, estado=state,
                created_at=created, updated_at=updated, editable=identity is not None)


def select(items, start=None, end=None, kind=None, category=None, query=None):
    if start and end and start > end:
        raise Problem(422, "invalid_range", "El intervalo de fechas es inválido.")
    return sorted(
        (m for m in items if
         (start is None or m["fecha"] is not None and m["fecha"] >= start.isoformat()) and
         (end is None or m["fecha"] is not None and m["fecha"] <= end.isoformat()) and
         (kind is None or m["tipo"] == kind) and
         (category is None or m["categoria"].casefold() == category.casefold()) and
         (query is None or query.casefold() in m["descripcion"].casefold())),
        key=lambda m: (m["fecha"] or m.get("periodo", ""), m["id"] or m["local_key"]), reverse=True,
    )


def summary(items):
    totals = {"Entrada": Decimal(0), "Salida": Decimal(0)}
    categories, months = {}, {}
    for item in items:
        amount, kind = Decimal(item["monto"]), item["tipo"]
        totals[kind] += amount
        category = (kind, item["categoria"])
        categories[category] = categories.get(category, Decimal(0)) + amount
        month = months.setdefault(item.get("periodo") or item["fecha"][:7],
                                  {"Entrada": Decimal(0), "Salida": Decimal(0)})
        month[kind] += amount
    return {
        "entradas": format(totals["Entrada"], ".2f"),
        "salidas": format(totals["Salida"], ".2f"),
        "neto": format(totals["Entrada"] - totals["Salida"], ".2f"),
        "cantidad": len(items),
        "meses": {k: {t: format(v, ".2f") for t, v in total.items()} for k, total in sorted(months.items())},
        "categorias": [{"tipo": t, "categoria": c, "monto": format(v, ".2f")}
                       for (t, c), v in sorted(categories.items())],
    }
