from fastapi import FastAPI, Request, status
from fastapi.responses import JSONResponse


class UpstreamServiceError(Exception):
    """Raised when task-service cannot be reached or returns an invalid response."""

    def __init__(self, message: str = "Upstream task-service unavailable") -> None:
        self.code = "UPSTREAM_UNAVAILABLE"
        self.message = message
        self.status_code = status.HTTP_502_BAD_GATEWAY
        super().__init__(message)


def register_exception_handlers(app: FastAPI) -> None:
    @app.exception_handler(UpstreamServiceError)
    async def handle_upstream_error(_: Request, exc: UpstreamServiceError) -> JSONResponse:
        return JSONResponse(
            status_code=exc.status_code,
            content={"success": False, "error": {"code": exc.code, "message": exc.message}},
        )
