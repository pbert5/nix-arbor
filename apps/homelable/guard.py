"""Serialize the inventory writer's conditional save with native editor writes."""
import asyncio
from uuid import uuid4


class CanvasGuard:
    def __init__(self, app):
        self.app = app
        self.lock = asyncio.Lock()
        self.version = uuid4().hex.encode()

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        write = scope["method"] not in ("GET", "HEAD", "OPTIONS")
        writer = b"x-mcp-service-key" in dict(scope["headers"])
        canvas = scope["path"].rstrip("/") == "/api/v1/canvas"
        if not write and not (writer and canvas):
            return await self.app(scope, receive, send)

        async with self.lock:
            if write:
                if writer and scope["path"].rstrip("/") == "/api/v1/canvas/save":
                    if dict(scope["headers"]).get(b"if-match") != self.version:
                        await send(dict(type="http.response.start", status=412, headers=[]))
                        return await send(dict(type="http.response.body", body=b""))
                # Invalidate on every attempt, including a partial or failed write.
                self.version = uuid4().hex.encode()
                return await self.app(scope, receive, send)

            async def with_version(message):
                if message["type"] == "http.response.start":
                    message["headers"].append((b"x-arbor-generation", self.version))
                await send(message)

            return await self.app(scope, receive, with_version)


def create_app():
    from app.main import app
    return CanvasGuard(app)
