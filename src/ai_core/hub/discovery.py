"""Service discovery."""
from __future__ import annotations
import logging
from ai_core.services.geniex import GenieXService
from ai_core.services.genie import GenieService
from ai_core.services.foundry import FoundryService
from ai_core.services.ollama import OllamaService
from ai_core.services.litellm import LiteLLMService
from ai_core.services.llamacpp import LlamaCppService
from ai_core.utils.port import scan_ports, PortInfo
logger = logging.getLogger(__name__)

PORTS = {"geniex": [18181, 18182], "genie": [8912, 8911],
         "foundry": [5272], "ollama": [11434],
         "litellm": [4000], "llamacpp": [8080, 8081]}

class ServiceRegistry:
    def __init__(self):
        self._svcs = {
            "geniex": GenieXService(), "genie": GenieService(),
            "foundry": FoundryService(), "ollama": OllamaService(),
            "litellm": LiteLLMService(), "llamacpp": LlamaCppService(),
        }

    def get(self, name: str):
        return self._svcs.get(name)

    def list_names(self) -> list[str]:
        return list(self._svcs.keys())

    async def discover(self) -> dict[str, PortInfo]:
        ap = set()
        for ps in PORTS.values():
            ap.update(ps)
        results = await scan_ports("127.0.0.1", sorted(ap))
        pm = {r.port: r for r in results}
        d = {}
        for name, ps in PORTS.items():
            for p in ps:
                if p in pm and pm[p].open:
                    d[name] = pm[p]
                    break
        return d

    async def status_all(self) -> dict:
        r = {}
        for n, s in self._svcs.items():
            try:
                r[n] = await s.status()
            except Exception as e:
                from ai_core.services.base import ServiceStatus
                r[n] = ServiceStatus(n, n, "unknown", error=str(e))
        return r

    def get_healthy(self, statuses: dict) -> list[str]:
        return [n for n, s in statuses.items() if s.healthy]

_reg = None
def get_registry():
    global _reg
    if _reg is None:
        _reg = ServiceRegistry()
    return _reg
