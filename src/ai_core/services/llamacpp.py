"""llama.cpp."""
from __future__ import annotations
import logging
from typing import Any
import httpx
from ai_core.services.base import ServiceBase
from ai_core.utils.process import ServiceProcess
logger = logging.getLogger(__name__)

class LlamaCppService(ServiceBase):
    def __init__(self, port=8080, executable="", model_path=""):
        super().__init__("llamacpp", "llama.cpp", port=port)
        self.executable = executable
        self.model_path = model_path
        self._client = None

    def _c(self):
        if self._client is None:
            self._client = httpx.AsyncClient(base_url=f"http://127.0.0.1:{self.port}",
                                              timeout=httpx.Timeout(120, connect=5))
        return self._client

    def to_service_process(self) -> ServiceProcess | None:
        if not self.executable:
            return None
        args = ["--host", "127.0.0.1", "--port", str(self.port)]
        if self.model_path:
            args.extend(["--model", self.model_path])
        return ServiceProcess(self.name, self.executable, args=args,
                              port=self.port, process_name="llama-server")

    async def infer(self, **kw) -> dict:
        p = {"messages": kw.get("messages", []), "temperature": kw.get("temperature", 0.7),
             "max_tokens": kw.get("max_tokens", 2048)}
        if kw.get("model"):
            p["model"] = kw["model"]
        try:
            r = await self._c().post("/v1/chat/completions", json=p, timeout=120)
            r.raise_for_status()
            return r.json()
        except Exception as e:
            return {"error": str(e), "status": "error"}
