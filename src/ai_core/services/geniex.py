"""GenieX NPU."""
from __future__ import annotations
import logging
from typing import Any
import httpx
from ai_core.services.base import ServiceBase, ServiceStatus
from ai_core.utils.process import ServiceProcess
logger = logging.getLogger(__name__)

class GenieXService(ServiceBase):
    def __init__(self, port=18181, executable=""):
        super().__init__("geniex", "GenieX NPU", port=port)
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
        return ServiceProcess(self.name, self.executable, port=self.port,
                              process_name="GenieAPIService")

    async def status(self) -> ServiceStatus:
        base = await super().status()
        models = []
        if base.port_open:
            try:
                r = await self._c().get("/v1/models", timeout=5)
                if r.status_code == 200:
                    d = r.json()
                    if isinstance(d, dict) and "data" in d:
                        models = [m.get("id", str(m)) for m in d["data"]]
            except Exception:
                pass
        return ServiceStatus(self.name, self.display_name, self.service_type,
                             base.running, self.port, base.port_open,
                             base.pid, base.uptime, base.healthy, models=models)

    async def list_models(self) -> list[str]:
        try:
            r = await self._c().get("/v1/models", timeout=10)
            if r.status_code == 200:
                d = r.json()
                if isinstance(d, list):
                    return [m.get("id", str(m)) for m in d]
                elif isinstance(d, dict) and "data" in d:
                    return [m.get("id", str(m)) for m in d["data"]]
            return []
        except Exception:
            return []

    async def infer(self, **kw) -> dict:
        p = {"model": kw.get("model", "default"), "messages": kw.get("messages", []),
             "temperature": kw.get("temperature", 0.7), "max_tokens": kw.get("max_tokens", 2048)}
        try:
            r = await self._c().post("/v1/chat/completions", json=p, timeout=120)
            r.raise_for_status()
            return r.json()
        except Exception as e:
            return {"error": str(e), "status": "error"}
