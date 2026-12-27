import json
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient
from google.auth.exceptions import RefreshError, TransportError
from googleapiclient.errors import HttpError

import app.sheets as sheets_module
from app.config import Settings
from app.domain import Problem
from app.main import make_app
from app.sheets import Google, google_credential_source, parse_google_credentials

KEY = "synthetic-test-credential-with-32-bytes"
SPREADSHEET = "synthetic-spreadsheet-id-not-real"


class FakeCredentials:
    calls = []

    @classmethod
    def from_service_account_info(cls, info, scopes):
        cls.calls.append(("info", info, scopes))
        return object()

    @classmethod
    def from_service_account_file(cls, path, scopes):
        cls.calls.append(("file", path, scopes))
        return object()


class FakeService:
    def spreadsheets(self):
        return object()


class Reply:
    def __init__(self, status, headers=None):
        self.status = status
        self.reason = "synthetic"
        self.headers = headers or {}

    def get(self, key, default=None):
        return self.headers.get(key, default)


def google_error(status, payload, headers=None):
    content = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
    return HttpError(Reply(status, headers), content)


class FailingRequest:
    def __init__(self, error):
        self.error = error

    def execute(self, num_retries=0):
        raise self.error


def settings(**values):
    base = dict(_env_file=None, app_api_key=KEY, spreadsheet_id=SPREADSHEET,
                google_creds_json="", google_creds_path="")
    return Settings(**base | values)


def test_credential_source_prefers_json_and_ignores_blank_values():
    both = Settings(_env_file=None, spreadsheet_id=SPREADSHEET,
                    google_creds_path="missing.json",
                    google_creds_json='{"type":"service_account"}')
    assert google_credential_source(both) == "env_json"
    blank_json = Settings(_env_file=None, spreadsheet_id=SPREADSHEET,
                          google_creds_path="service_account.json",
                          google_creds_json="   ")
    assert google_credential_source(blank_json) == "file"
    assert google_credential_source(settings()) == "none"


def test_json_has_priority_over_path_during_initialization(monkeypatch):
    FakeCredentials.calls = []
    monkeypatch.setattr(sheets_module, "Credentials", FakeCredentials)
    monkeypatch.setattr(sheets_module, "build", lambda *args, **kwargs: FakeService())
    monkeypatch.setattr(sheets_module.google_auth_httplib2, "AuthorizedHttp",
                        lambda creds, http: object())
    config = settings(google_creds_path="missing-file.json",
                      google_creds_json=' {"type":"service_account","project_id":"synthetic"} ')
    Google(config)
    assert len(FakeCredentials.calls) == 1
    assert FakeCredentials.calls[0][0] == "info"
    assert FakeCredentials.calls[0][1]["project_id"] == "synthetic"


def test_json_normalizes_bom_and_escaped_private_key_newlines():
    raw = "\ufeff" + json.dumps({"type": "service_account",
                                 "private_key": "line1\\nline2"})
    parsed = parse_google_credentials(raw)
    assert parsed["private_key"] == "line1\nline2"


def test_json_accepts_double_encoded_json(monkeypatch):
    FakeCredentials.calls = []
    monkeypatch.setattr(sheets_module, "Credentials", FakeCredentials)
    monkeypatch.setattr(sheets_module, "build", lambda *args, **kwargs: FakeService())
    monkeypatch.setattr(sheets_module.google_auth_httplib2, "AuthorizedHttp",
                        lambda creds, http: object())
    inner = json.dumps({"type": "service_account", "project_id": "wrapped"})
    Google(settings(google_creds_json=json.dumps(inner)))
    assert FakeCredentials.calls[0][1]["project_id"] == "wrapped"


@pytest.mark.parametrize("config, code, reason", [
    (settings(), "google_unconfigured", "credentials_missing"),
    (settings(spreadsheet_id="  "), "google_unconfigured", "spreadsheet_id_missing"),
    (settings(google_creds_json="not-json", google_creds_path="missing.json"),
     "google_credentials_invalid", None),
    (settings(google_creds_json='["not","an","object"]'),
     "google_credentials_invalid", None),
    (settings(google_creds_json="", google_creds_path="missing-file.json"),
     "google_credentials_invalid", None),
])
def test_invalid_google_configuration_is_classified(config, code, reason, caplog):
    caplog.set_level("WARNING")
    with pytest.raises(Problem) as error:
        Google(config)
    assert error.value.code == code
    if reason:
        assert error.value.details == {"reason": reason}
    assert SPREADSHEET not in caplog.text
    assert KEY not in caplog.text
    assert "not-json" not in caplog.text


@pytest.mark.parametrize("http_status, payload, action, expected, retry", [
    (401, {"error": {"status": "UNAUTHENTICATED", "message": "Invalid Credentials"}},
     "read", "google_auth", None),
    (403, {"error": {"status": "PERMISSION_DENIED", "errors": [{"reason": "forbidden"}]}},
     "read", "google_permission", None),
    (403, {"error": {"status": "PERMISSION_DENIED", "errors": [{"reason": "accessNotConfigured"}],
                     "message": "Google Sheets API has not been used in project 1 before or it is disabled."}},
     "read", "google_api_disabled", None),
    (403, {"error": {"status": "RESOURCE_EXHAUSTED", "errors": [{"reason": "rateLimitExceeded"}]}},
     "read", "google_quota", None),
    (404, {"error": {"status": "NOT_FOUND", "message": "Requested entity was not found."}},
     "read", "google_spreadsheet_not_found", None),
    (429, {"error": {"status": "RESOURCE_EXHAUSTED"}}, "read", "google_quota", 30),
    (500, {"error": {"status": "INTERNAL"}}, "read", "google_unavailable", None),
    (400, {"error": {"status": "INVALID_ARGUMENT"}}, "read", "google_read_error", None),
    (400, {"error": {"status": "INVALID_ARGUMENT"}}, "write", "google_write_error", None),
    (404, {"error": {"status": "NOT_FOUND", "message": "Unable to parse range: Missing!A1:B2"}},
     "read", "google_read_error", None),
    (404, {"error": {"status": "NOT_FOUND", "message": "Unable to parse range: Missing!A1:B2"}},
     "write", "google_write_error", None),
])
def test_google_http_errors_have_specific_codes(http_status, payload, action, expected, retry):
    google = object.__new__(Google)
    request = FailingRequest(google_error(http_status, payload,
                                          {"retry-after": str(retry)} if retry else None))
    with pytest.raises(Problem) as error:
        google.execute(request, action)
    assert error.value.code == expected
    if retry:
        assert error.value.retry == retry


def test_google_transport_and_auth_exceptions_are_distinguished():
    google = object.__new__(Google)
    with pytest.raises(Problem) as auth:
        google.execute(FailingRequest(RefreshError("invalid_grant")))
    assert auth.value.code == "google_auth"
    with pytest.raises(Problem) as transport:
        google.execute(FailingRequest(TransportError("connection reset")))
    assert transport.value.code == "google_unavailable"
    with pytest.raises(Problem) as network:
        google.execute(FailingRequest(OSError("network unreachable")))
    assert network.value.code == "google_unavailable"


def test_diagnose_reports_ready_book_without_financial_data(repository):
    result = repository.diagnose()
    assert result["ok"] is True
    assert result["checks"]["authenticated"] is True
    assert result["checks"]["spreadsheet_accessible"] is True
    assert result["checks"]["sheets"]["movimientos"] is True
    assert result["checks"]["structure_ready"] is True


def test_missing_configured_sheet_is_reported(repository):
    original = repository.google.metadata

    def without_active():
        meta = original()
        return {**meta, "sheets": [sheet for sheet in meta["sheets"]
                                   if sheet["properties"]["title"] != "Movimientos"]}

    repository.google.metadata = without_active
    with pytest.raises(Problem) as error:
        repository.read()
    assert error.value.code == "google_sheet_missing"
    assert error.value.details == {"missing": ["movimientos"]}
    diagnosis = repository.diagnose()
    assert diagnosis["ok"] is False
    assert diagnosis["error_code"] == "google_sheet_missing"
    assert diagnosis["checks"]["sheets"]["movimientos"] is False


def test_diagnose_endpoint_requires_api_key_and_hides_secrets(repository):
    client = TestClient(make_app(repository.settings, repository))
    assert client.get("/api/v1/diagnostico").status_code == 401
    assert client.get("/api/v1/diagnostico",
                      headers={"X-API-Key": "bad"}).status_code == 401
    headers = {"X-API-Key": repository.settings.app_api_key.get_secret_value()}
    response = client.get("/api/v1/diagnostico", headers=headers)
    assert response.status_code == 200
    body = response.json()
    assert body["ok"] is True
    assert body["error"] is None
    assert body["configuration"]["api_key_configured"] is True
    assert body["google"]["structure_ready"] is True
    text = response.text
    assert repository.settings.app_api_key.get_secret_value() not in text
    assert "fixture-booksheet" not in text
    assert "private_key" not in text
    assert "client_email" not in text


def test_diagnose_endpoint_explains_configuration_failure_without_repository():
    client = TestClient(make_app(settings()))
    headers = {"X-API-Key": KEY}
    response = client.get("/api/v1/diagnostico", headers=headers)
    assert response.status_code == 200
    body = response.json()
    assert body["ok"] is False
    assert body["configuration"]["google_credentials_source"] == "none"
    assert body["error"]["code"] == "google_unconfigured"
    assert body["error"]["details"] == {"reason": "credentials_missing"}
    assert SPREADSHEET not in response.text
    assert KEY not in response.text


def test_diagnose_endpoint_reports_invalid_json_even_if_path_is_set(monkeypatch):
    FakeCredentials.calls = []
    monkeypatch.setattr(sheets_module, "Credentials", FakeCredentials)
    config = settings(google_creds_path="service_account.json",
                      google_creds_json='{"type": "service_account", "private_key": "not-a-key"')
    client = TestClient(make_app(config))
    response = client.get("/api/v1/diagnostico", headers={"X-API-Key": KEY})
    assert response.status_code == 200
    body = response.json()
    assert body["ok"] is False
    assert body["configuration"]["google_credentials_source"] == "env_json"
    assert body["error"]["code"] == "google_credentials_invalid"
    assert body["error"]["details"] == {"source": "env_json"}
    assert "private_key" not in response.text
    assert "not-a-key" not in response.text


def test_diagnose_endpoint_reports_google_permission_error(repository, monkeypatch):
    def denied():
        raise Problem(503, "google_permission",
                      "La cuenta de servicio no tiene permiso sobre el libro de Google Sheets.")

    monkeypatch.setattr(repository.google, "metadata", denied)
    client = TestClient(make_app(repository.settings, repository))
    headers = {"X-API-Key": repository.settings.app_api_key.get_secret_value()}
    response = client.get("/api/v1/diagnostico", headers=headers)
    assert response.status_code == 200
    body = response.json()
    assert body["ok"] is False
    assert body["error"]["code"] == "google_permission"
    assert body["google"]["authenticated"] is None
