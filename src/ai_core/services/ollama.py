"""Ollama."""
from __future__ import annotations
import logging
from typing import Any
import httpx
from ai_core.services.base import ServiceBase
from ai_core.utils.process import ServiceProcess
logger = logging.getLogger(__name__)

class OllamaService(ServiceBase):
    def __init__(self, port=11434, executable=""):
        super().__init__("ollama", "Ollama", port=port)
        self.executable = executable
        self._client = None

    def _c(self):
        if self._client is None:
            self._client = httpx.AsyncClient(base_url=f"http://127.0.0.1:{self.port}",
                                              timeout=httpx.Timeout(120, connect=5))
        return self._client

    def to_service_process(self) -> ServiceProcess | None:
        if not self.executable:
            return None
        return ServiceProcess(self.name, self.executable, args=["serve"],
                              port=self.port, process_name="ollama")

    async def status(self) -> ServiceStatus:
        base = await super().status()
        models = []
        ver = None
        if base.port_open:
            try:
                r = await self._c().get("/api/version", timeout=5)
                if r.status_code == 200:
                    ver = r.json().get("version")
                r2 = await self._c().get("/api/tags", timeout=10)
                if r2.status_code == 200:
                    models = [m.get("name","") for m in r2.json().get("models",[])]
            except Exception:
                pass
        return ServiceStatus(self.name, self.display_name, self.service_type,
                             base.running, self.port, base.port_open,
                             base.pid, base.uptime, base.healthy,
                             version=ver, models=models)

    async def list_models(self) -> list[str]:
        try:
            r = await self._c().get("/api/tags", timeout=10)
            if r.status_code == 200:
                return [m.get("name","") for m in r.json().get("models",[])]
            return []
        except Exception:
            return []

    async def infer(self, **kw) -> dict:
        p = {"model": kw.get("model", "qwen2.5:7b"), "messages": kw.get("messages", []),
             "temperature": kw.get("temperature", 0.7), "max_tokens": kw.get("max_tokens", 2048)}
        try:
            r = await self._c().post("/v1/chat/completions", json=p, timeout=120)
            r.raise_for_status()
            return r.json()
        except Exception as e:
            return {"error": str(e), "status": "error"}
