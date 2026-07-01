"""Service discovery & registry for ai-core."""

import asyncio
import logging

from ai_core.services.geniex import GenieXService
from ai_core.services.foundry import FoundryService
from ai_core.services.ollama import OllamaService
from ai_core.services.litellm import LiteLLMService
from ai_core.services.llamacpp import LlamaCppService
from ai_core.utils.port import scan_ports, PortInfo

logger = logging.getLogger(__name__)

# Ports to scan for each service
PORTS: dict[str, list[int]] = {
    "geniex": [18181, 18182],
    "foundry": [5272],
    "ollama": [11434],
    "litellm": [4000],
    "llamacpp": [8080, 8081],
}


class ServiceRegistry:
    """Registry of known AI services with health checking."""

    def __init__(self) -> None:
        self._svcs: dict[str, object] = {
            "geniex": GenieXService(),
            "foundry": FoundryService(),
            "ollama": OllamaService(),
            "litellm": LiteLLMService(),
            "llamacpp": LlamaCppService(),
        }

    def get(self, name: str) -> object | None:
        return self._svcs.get(name)

    def list_names(self) -> list[str]:
        return list(self._svcs.keys())

    async def discover(self) -> dict[str, list[int]]:
        """Scan ports and return discovered active services."""
        all_ports = [p for ports in PORTS.values() for p in ports]
        results = await scan_ports(all_ports)
        open_ports = {r.port for r in results if r.open}
        discovered: dict[str, list[int]] = {}
        for name, ports in PORTS.items():
            active = [p for p in ports if p in open_ports]
            if active:
                discovered[name] = active
        logger.info("Discovered services: %s", discovered)
        return discovered

    async def status_all(self) -> dict[str, object]:
        """Check status of all registered services."""
        results: dict[str, object] = {}
        for name, svc in self._svcs.items():
            try:
                svc_with_status = getattr(svc, "status", None)
                if callable(svc_with_status):
                    status = await svc_with_status()
                else:
                    status = {"running": False, "error": "No status method"}
            except Exception as e:
                logger.warning("Status check failed for %s: %s", name, e)
                status = {"running": False, "error": str(e)}
            results[name] = status
        return results

    def get_healthy(self, statuses: dict) -> dict[str, object]:
        """Filter to only healthy services."""
        return {
            name: st
            for name, st in statuses.items()
            if isinstance(st, dict) and st.get("running")
        }


_registry: ServiceRegistry | None = None


def get_registry() -> ServiceRegistry:
    global _registry
    if _registry is None:
        _registry = ServiceRegistry()
    return _registry
