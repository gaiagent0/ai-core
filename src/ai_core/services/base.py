"""Base service class."""
from __future__ import annotations
import logging
from abc import ABC, abstractmethod
from typing import Any
from ai_core.utils.port import check_port
from ai_core.utils.process import ServiceProcess
logger = logging.getLogger(__name__)

class ServiceStatus:
    def __init__(self, name: str, display_name: str, service_type: str,
                 running=False, port=None, port_open=False, pid=None,
                 uptime="N/A", healthy=False, version=None, models=None,
                 error=None):
        self.name = name
        self.display_name = display_name
        self.service_type = service_type
        self.running = running
        self.port = port
        self.port_open = port_open
        self.pid = pid
        self.uptime = uptime
        self.healthy = healthy
        self.version = version
        self.models = models or []
        self.error = error

    def to_dict(self) -> dict:
        return {"name": self.name, "display_name": self.display_name,
                "type": self.service_type, "running": self.running,
                "port": self.port, "port_open": self.port_open,
                "pid": self.pid, "uptime": self.uptime, "healthy": self.healthy,
                "version": self.version, "models": self.models, "error": self.error}

    def __repr__(self) -> str:
        return f"[{'OK' if self.healthy else 'STOP'}] {self.display_name} ({self.name}) port {self.port}"

class ServiceBase(ABC):
    def __init__(self, name: str, display_name: str, service_type="inference",
                 port=None, health_endpoint="/"):
        self.name = name
        self.display_name = display_name
        self.service_type = service_type
        self.port = port
        self.health_endpoint = health_endpoint
        self._process: ServiceProcess | None = None

    @abstractmethod
    def to_service_process(self) -> ServiceProcess | None: ...

    async def status(self) -> ServiceStatus:
        if self._process:
            h = await self._process.health_check()
            return ServiceStatus(self.name, self.display_name, self.service_type,
                                 h["running"], h["port"], h["port_open"],
                                 h["pid"], h["uptime"], h["healthy"])
        po = False
        if self.port:
            po = await check_port("127.0.0.1", self.port)
        return ServiceStatus(self.name, self.display_name, self.service_type,
                             running=po, port=self.port, port_open=po, healthy=po)

    async def start(self, timeout=30.0) -> bool:
        if self._process is None:
            sp = self.to_service_process()
            if sp is None:
                return False
            self._process = sp
        return await self._process.start(timeout=timeout)

    async def stop(self, force=False) -> bool:
        if self._process is None:
            return False
        return await self._process.stop(force=force)

    async def infer(self, **kw) -> dict:
        return {"error": "not implemented"}
