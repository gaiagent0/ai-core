"""LiteLLM (WSL2)."""
from __future__ import annotations
import asyncio
import logging
import os
from pathlib import Path
from typing import Any
import httpx
from ai_core.services.base import ServiceBase, ServiceStatus
from ai_core.utils.port import check_port
from ai_core.utils.wsl import get_wsl
logger = logging.getLogger(__name__)

class LiteLLMService(ServiceBase):
    def __init__(self, port=4000, project_root=""):
        super().__init__("litellm", "LiteLLM Proxy", service_type="gateway", port=port)
        self.project_root = project_root or "C:/AI/apps/ai-core"
        self._wsl = get_wsl()
        self._client = None

    def _c(self):
        if self._client is None:
            self._client = httpx.AsyncClient(base_url=f"http://127.0.0.1:{self.port}",
                                              timeout=httpx.Timeout(60, connect=5))
        return self._client

    def to_service_process(self):
        return None

    async def status(self) -> ServiceStatus:
        po = await check_port("127.0.0.1", self.port)
        models = []
        if po:
            try:
                r = await self._c().get("/v1/models", timeout=5)
                if r.status_code == 200:
                    d = r.json()
                    if isinstance(d, dict) and "data" in d:
                        models = [m.get("id", str(m)) for m in d["data"]]
            except Exception:
                pass
        return ServiceStatus(self.name, self.display_name, self.service_type,
                             running=po, port=self.port, port_open=po, healthy=po,
                             models=models)

    async def start(self, timeout=60.0) -> bool:
        if await check_port("127.0.0.1", self.port):
            return True
        wr = self._wsl.windows_to_wsl_path(self.project_root)
        script = f"{wr}/wsl/start-litellm.sh"
        env = {"LITELLM_PORT": str(self.port)}
        ep = Path(self.project_root) / "config" / ".env"
        if ep.exists():
            with open(ep) as f:
                for line in f:
                    line = line.strip()
                    if line and not line.startswith("#") and "=" in line:
                        k, v = line.split("=", 1)
                        env[k.strip()] = v.strip().strip("'\"")
        try:
            await self._wsl.run(f"bash {script}", timeout=timeout)
            for _ in range(int(timeout/2)):
                if await check_port("127.0.0.1", self.port):
                    return True
                await asyncio.sleep(1)
            return False
        except Exception:
            return False

    async def stop(self, force=False) -> bool:
        try:
            await self._wsl.run("pkill -f litellm 2>/dev/null; rm -f /tmp/litellm.pid", timeout=10)
            return True
        except Exception:
            return False

    async def list_models(self) -> list[str]:
        try:
            r = await self._c().get("/v1/models", timeout=10)
            if r.status_code == 200:
                d = r.json()
                if isinstance(d, dict) and "data" in d:
                    return [m.get("id", str(m)) for m in d["data"]]
            return []
        except Exception:
            return []

    async def infer(self, **kw) -> dict:
        p = {"model": kw.get("model", "default"), "messages": kw.get("messages", []),
             "temperature": kw.get("temperature", 0.7), "max_tokens": kw.get("max_tokens", 2048)}
        hdrs = {"Authorization": f"Bearer {os.environ.get('LITELLM_API_KEY', 'sk-local-vivo2')}"}
        try:
            r = await self._c().post("/v1/chat/completions", json=p, headers=hdrs, timeout=120)
            r.raise_for_status()
            return r.json()
        except Exception as e:
            return {"error": str(e), "status": "error"}
