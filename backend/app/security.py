import hmac
import logging
import time
from threading import Lock
from uuid import uuid4

from starlette.responses import JSONResponse

from .domain import Problem

log = logging.getLogger("banksheetmobile")


def error_response(request, problem):
    return JSONResponse(
        {"error": {"code": problem.code, "message": problem.message,
                   "request_id": request.state.request_id, "details": problem.details}},
        status_code=problem.status,
        headers={"Retry-After": str(problem.retry)} if problem.retry else None,
    )


class Traffic:
    def __init__(self):
        self.lock = Lock()
        self.buckets = {}
        self.window = -1

    def allowed(self, identity, limit):
        with self.lock:
            window = int(time.monotonic() // 60)
            if self.window != window:
                self.window, self.buckets = window, {}
            if identity not in self.buckets and len(self.buckets) >= 2048:
                return False
            self.buckets[identity] = self.buckets.get(identity, 0) + 1
            return self.buckets[identity] <= limit


def install_security(app, settings):
    traffic = Traffic()
    secret = settings.app_api_key.get_secret_value().encode() if settings.app_api_key else b""

    @app.middleware("http")
    async def protect(request, call_next):
        start = time.monotonic()
        request.state.request_id = uuid4().hex
        try:
            if request.url.path != "/health" and request.method != "OPTIONS":
                client = request.client.host if request.client else "unknown"
                supplied = request.headers.get("X-API-Key", "").encode()
                if len(secret) < 32:
                    raise Problem(503, "auth_unconfigured", "Configura la credencial del servidor.")
                if len(supplied) > 512 or not hmac.compare_digest(secret, supplied):
                    if not traffic.allowed(("denied", client), 12):
                        raise Problem(429, "rate_limit", "Demasiadas solicitudes.", retry=60)
                    raise Problem(401, "invalid_key", "Actualiza la credencial de acceso.")
                if not traffic.allowed("authorized", 180):
                    raise Problem(429, "rate_limit", "Demasiadas solicitudes.", retry=60)
            if request.method in {"POST", "PATCH", "PUT"}:
                body = bytearray()
                async for chunk in request.stream():
                    body.extend(chunk)
                    if len(body) > 16384:
                        raise Problem(400, "body_too_large", "La petición supera el tamaño permitido.")
                request._body = bytes(body)
            response = await call_next(request)
        except Problem as exc:
            response = error_response(request, exc)
        except Exception:
            response = error_response(request, Problem(500, "internal", "Error interno del servidor."))
        response.headers["X-Request-ID"] = request.state.request_id
        response.headers["Cache-Control"] = "no-store"
        log.info("request_id=%s status=%d duration_ms=%d",
                 request.state.request_id, response.status_code, (time.monotonic() - start) * 1000)
        return response
