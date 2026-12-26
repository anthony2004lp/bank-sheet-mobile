import json

from pydantic import ValidationError

from .domain import (ACTIVE_LABEL, DELETED_COL, FIELDS, INACTIVE_LABEL, STATUS_COL,
                     Fields, HistoricalFields, Problem, digest, movement, now)
from .sheets import LOCK, WRITABLE_CELL, blocked, typed, update


class Ledger:
    def __init__(self, repository):
        self.repository = repository

    def apply(self, action, identity, operation, revision=None, changes=None, *, reconcile=False):
        if identity == operation:
            raise Problem(422, "operation_id_equals_entity", "Usa UUID distintos para movimiento y operación.")
        repo = self.repository
        changes = changes or {}
        fingerprint = digest([action, identity, revision, changes])
        token = f"{operation}:{fingerprint}"
        with LOCK:
            repo.require_metadata()
            state = repo.read()
            row = state.find(identity)
            if any(entry.item["id"] != identity and (entry.last_op or "").split(":")[0] == operation
                   for entry in state.active + state.trash):
                raise Problem(409, "operation_reused", "El identificador de operación pertenece a otro movimiento.")
            target = "papelera" if action == "DELETE" else "activo"
            if row and (row.last_op or "").split(":")[0] == operation:
                if row.last_op != f"{token}:{row.item['revision']}" or row.item["estado"] != target:
                    raise Problem(409, "uncertain", "La operación anterior ya no coincide con el libro.")
                return self.result(row.item, operation, True)
            if action == "CREATE" and row:
                fields = self.validate(changes)
                desired = movement(identity, fields, period=self.period(fields))
                if row.item["estado"] == target and row.item["revision"] == desired["revision"]:
                    return self.result(row.item, operation, True)
                raise Problem(409, "duplicate_id", "Ya existe un movimiento distinto con ese identificador.")
            if action != "CREATE":
                if not row or row.item["revision"] != revision:
                    raise Problem(409, "revision_conflict", "El movimiento cambió o ya no existe en Sheets.")
                previous = "papelera" if action == "RESTORE" else "activo"
                if row.item["estado"] != previous:
                    raise Problem(409, "state_conflict", "El estado del movimiento cambió en Sheets.")
            if reconcile:
                raise Problem(409, "uncertain", "Sheets no conserva evidencia del último envío. Revisa el libro.")
            if not repo.settings.writes_enabled:
                raise Problem(503, "writes_disabled", "Las escrituras todavía no están habilitadas.")
            if action in {"DELETE", "RESTORE"} and (
                not repo.mapping.trash_approved or (not repo.mapping.logical_delete and state.trash_id is None)
            ):
                raise Problem(503, "trash_disabled", "La estrategia de papelera requiere aprobación.")
            historical = bool(row and row.item.get("periodo") and row.item["fecha"] is None)
            fields = self.validate({**({k: row.item[k] for k in FIELDS} if row else {}), **changes}, historical)
            if action == "CREATE" or (action == "UPDATE" and any(
                key in changes and changes[key] != row.item[key] for key in ("tipo", "categoria")
            )):
                self.check_category(fields, state.catalog)
            stamp = now()
            created = stamp if not row else row.item["created_at"]
            updated = stamp
            deleted = None
            if repo.mapping.logical_delete:
                if not row:
                    updated = None
                else:
                    deleted = stamp if action == "DELETE" else row.item.get("deleted_at")
                    if action in {"DELETE", "RESTORE"}:
                        updated = row.item["updated_at"]
            period = self.period(fields) if not row or ("fecha" in changes and
                       fields.fecha is not None and fields.fecha.isoformat() != row.item["fecha"]) else row.item.get("periodo")
            desired = movement(identity, fields, target, created, updated, deleted, period)
            token += ":" + desired["revision"]
            requests = self.requests(action, state, row, fields, desired, token)
            try:
                repo.google.batch(requests)
            except Problem as exc:
                if exc.status in (429, 503) and exc.code in {"google_unavailable", "google_quota"}:
                    raise Problem(exc.status, "mutation_unconfirmed", "Revisa el resultado del último envío.",
                                  retry=exc.retry) from None
                raise
            try:
                confirmed = repo.read().find(identity)
            except Problem as exc:
                raise Problem(503, "mutation_unconfirmed", "No se pudo comprobar el último envío.",
                              retry=exc.retry) from None
            except Exception:
                raise Problem(503, "mutation_unconfirmed", "No se pudo comprobar el último envío.") from None
            if not confirmed or confirmed.last_op != token or confirmed.item != desired:
                raise Problem(409, "uncertain", "No se pudo confirmar el resultado. Revisa el libro.")
            return self.result(confirmed.item, operation, False)

    def period(self, fields):
        return fields.fecha.isoformat()[:7] if self.repository.mapping.period_column and fields.fecha else None

    def validate(self, data, historical=False):
        try:
            fields = (HistoricalFields if historical else Fields).model_validate(data)
        except ValidationError:
            raise Problem(422, "invalid_fields", "Revisa la fecha, el tipo, la categoría y el monto.") from None
        if len(fields.descripcion) > self.repository.settings.max_description:
            raise Problem(422, "invalid_description", "La descripción excede el límite del servidor.")
        return fields

    @staticmethod
    def check_category(fields, catalog):
        if not catalog["allow_free"] and not any(
            row["tipo"] in (None, fields.tipo) and row["categoria"] == fields.categoria
            for row in catalog["items"]
        ):
            raise Problem(422, "invalid_category", "Elige una categoría del catálogo de Google Sheets.")

    @staticmethod
    def result(item, operation, replay):
        return dict(ok=True, operation_id=operation, movimiento=item,
                    revision=item["revision"], replay=replay)

    def requests(self, action, state, row, fields, item, token):
        repo = self.repository
        mapping = repo.mapping
        entered = repo.input_cells(fields)
        meta = {"BSM_ID": item["id"], "BSM_CREATED_AT": item["created_at"],
                "BSM_UPDATED_AT": item["updated_at"], "BSM_LAST_OP": token}
        if mapping.logical_delete:
            if action in {"DELETE", "RESTORE"}:
                return repo.write_values(row.number, {
                    STATUS_COL: INACTIVE_LABEL if action == "DELETE" else ACTIVE_LABEL,
                    DELETED_COL: item.get("deleted_at"), "BSM_LAST_OP": token,
                })
            if action == "CREATE":
                meta[STATUS_COL] = ACTIVE_LABEL
        if action == "UPDATE":
            schema = Fields if row.item["fecha"] is not None else HistoricalFields
            old = repo.input_cells(schema.model_validate({f: row.item[f] for f in FIELDS}))
            changed = {key: value for key, value in entered.items() if old.get(key) != value}
            return repo.write_values(row.number, changed | {"BSM_UPDATED_AT": item["updated_at"],
                                                            "BSM_LAST_OP": token})
        if action == "CREATE":
            reserved = {entry.slot_guard for entry in state.trash}
            position = next((number for number in state.empty if number not in reserved), None)
            if position is None:
                raise blocked("La región aprobada no tiene filas libres. Revisa el mapeo.")
            return repo.template_copy(position, state.precomputed[position]) + repo.write_values(position, entered | meta)
        if action == "DELETE":
            original = [{k: cell[k] for k in WRITABLE_CELL if k in cell} for cell in row.original]
            for col, cell in enumerate(original):
                if ("formulaValue" in cell.get("userEnteredValue", {}) and
                    mapping.headers[col] not in mapping.formula_columns):
                    raise blocked("El traslado contiene una fórmula fuera de la estrategia aprobada.")
            archive = json.dumps({"item": item, "op": token, "cells": original, "slot": row.number},
                                 ensure_ascii=False, separators=(",", ":"))
            if len(archive.encode("utf-16-le")) // 2 > 45000:
                raise blocked("La fila supera la capacidad de archivo segura.")
            if state.trash_free is None and len(state.trash) >= repo.settings.max_rows:
                raise blocked("La papelera alcanzó el límite configurado.")
            archive_request = (update(state.trash_id, state.trash_free, 0, [typed(archive)])
                               if state.trash_free is not None else
                               {"appendCells": {"sheetId": state.trash_id,
                                                "rows": [{"values": [typed(archive)]}],
                                                "fields": "userEnteredValue"}})
            return [
                archive_request,
                update(mapping.sheet_id, row.number, 0, [{} for _ in original],
                       "userEnteredValue,textFormatRuns,note"),
            ]
        if row.slot_guard not in state.empty or state.precomputed[row.slot_guard]:
            raise Problem(409, "restore_slot_used", "La fila original está ocupada. Revisa el libro.")
        original = [dict(cell) for cell in row.original]
        for name, value in meta.items():
            col = mapping.headers.index(name)
            original[col].pop("userEnteredValue", None)
            original[col].update(typed(value))
        return [
            update(mapping.sheet_id, row.slot_guard, 0, original, ",".join(WRITABLE_CELL)),
            update(state.trash_id, row.number, 0, [{}]),
        ]
