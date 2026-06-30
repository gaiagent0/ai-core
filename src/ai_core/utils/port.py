"""Port scanning and detection utilities."""

from __future__ import annotations

import asyncio
import socket
from typing import NamedTuple


class PortInfo(NamedTuple):
    port: int
    open: bool
    service_name: str | None = None


async def check_port(host: str = "127.0.0.1", port: int = 80, timeout: float = 1.0) -> bool:
    try:
        _, writer = await asyncio.wait_for(
            asyncio.open_connection(host, port), timeout=timeout
        )
        writer.close()
        await writer.wait_closed()
        return True
    except (OSError, asyncio.TimeoutError):
        return False


async def scan_ports(
    host: str = "127.0.0.1",
    ports: list[int] | None = None,
    timeout: float = 1.0,
) -> list[PortInfo]:
    if ports is None:
        ports = [8912, 11434, 4000, 5272, 8080, 18181]
    tasks = [check_port(host, p, timeout) for p in ports]
    results = await asyncio.gather(*tasks)
    return [PortInfo(port=p, open=status) for p, status in zip(ports, results)]


def check_port_sync(host: str = "127.0.0.1", port: int = 80, timeout: float = 1.0) -> bool:
    try:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.settimeout(timeout)
        result = sock.connect_ex((host, port))
        sock.close()
        return result == 0
    except (OSError, socket.gaierror):
        return False
