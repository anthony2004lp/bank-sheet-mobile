from typing import Literal
from pydantic import Field, SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")
    app_env: Literal["development", "production"] = "production"
    app_api_key: SecretStr | None = None
    google_creds_path: str | None = None
    google_creds_json: SecretStr | None = None
    spreadsheet_id: str | None = None
    sheet_name: str = "Movimientos"
    catalog_sheet_name: str = "Catalogos"
    trash_sheet_name: str = "BSM_Papelera"
    sheet_mapping_path: str = "mapping.local.json"
    writes_enabled: bool = False
    allow_schema_maintenance: bool = False
    operations_sheet_name: str = ""
    google_timeout_seconds: int = Field(20, ge=2, le=60)
    max_rows: int = Field(5000, ge=1, le=20000)
    max_description: int = Field(500, ge=1, le=2000)
    max_response_bytes: int = Field(8000000, ge=65536)
    max_sync_attempts: int = Field(8, ge=1, le=15)
    max_sync_backoff_seconds: int = Field(1800, ge=60, le=3600)
    cors_origins: list[str] = []
    port: int = 8000
