"""Foundry Local NPU."""
from __future__ import annotations
import logging
from typing import Any
import httpx
from ai_core.services.base import ServiceBase
from ai_core.utils.process import ServiceProcess
logger = logging.getLogger(__name__)

class FoundryService(ServiceBase):
    def __init__(self, port=5272, executable=""):
        super().__init__("foundry", "Foundry Local NPU", port=port)
        self.executable = executable
        self._client = None

    def _c(self):
        if self._client is None:
            self._client = httpx.AsyncClient(base_url=f"http://127.0.0.1:{self.port}",
                                              timeout=httpx.Timeout(60, connect=5))
        return self._client

    def to_service_process(self) -> ServiceProcess | None:
        if not self.executable:
            return None
        return ServiceProcess(self.name, self.executable, port=self.port)

    async def infer(self, **kw) -> dict:
        p = {"model": kw.get("model", "default"), "messages": kw.get("messages", []),
             "temperature": kw.get("temperature", 0.7), "max_tokens": kw.get("max_tokens", 2048)}
        try:
            r = await self._c().post("/v1/chat/completions", json=p, timeout=60)
            r.raise_for_status()
            return r.json()
        except Exception as e:
            return {"error": str(e), "status": "error"}
