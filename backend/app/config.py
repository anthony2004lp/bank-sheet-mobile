from typing import Literal
from pydantic import Field, SecretStr, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

from .domain import digest


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")
    bsm_mode: Literal["test", "production"] = "production"
    app_env: Literal["development", "production"] = "production"
    app_api_key: SecretStr | None = None
    google_creds_path: str | None = None
    google_creds_json: SecretStr | None = None
    spreadsheet_id: str | None = None
    sheet_name: str = ""
    catalog_sheet_name: str = "Catalogos"
    trash_sheet_name: str = "BSM_Papelera"
    operations_sheet_name: str = ""
    sheet_mapping_path: str = "mapping.local.json"
    writes_enabled: bool = False
    allow_schema_maintenance: bool = False
    google_timeout_seconds: int = Field(20, ge=2, le=60)
    max_rows: int = Field(5000, ge=1, le=20000)
    max_description: int = Field(500, ge=1, le=2000)
    max_response_bytes: int = Field(8000000, ge=65536)
    max_sync_attempts: int = Field(8, ge=1, le=15)
    max_sync_backoff_seconds: int = Field(1800, ge=60, le=3600)
    cors_origins: list[str] = []
    port: int = 8000

    @model_validator(mode="after")
    def select_destination(self):
        movement = self.sheet_name.strip()
        operations = self.operations_sheet_name.strip()
        if self.bsm_mode == "test":
            if movement not in {"", "BSM_Pruebas"}:
                raise ValueError("El modo test no puede usar la hoja de producción Movimientos.")
            if operations not in {"", "BSM_Operaciones_Pruebas"}:
                raise ValueError("El modo test no puede usar el registro de producción BSM_Operaciones.")
            self.sheet_name = "BSM_Pruebas"
            self.operations_sheet_name = "BSM_Operaciones_Pruebas"
        else:
            if movement not in {"", "Movimientos"}:
                raise ValueError("El modo production solo puede usar la hoja Movimientos.")
            if operations not in {"", "BSM_Operaciones"}:
                raise ValueError("El modo production solo puede usar el registro BSM_Operaciones.")
            self.sheet_name = "Movimientos"
            self.operations_sheet_name = "BSM_Operaciones"
        return self

    @property
    def book_scope(self):
        return digest([
            self.spreadsheet_id,
            self.bsm_mode,
            self.sheet_name,
            self.operations_sheet_name,
        ])
