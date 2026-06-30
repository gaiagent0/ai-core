"""Process management — start, stop, status, and health checks."""

from __future__ import annotations

import asyncio
import logging
import os
import signal
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import psutil

from .port import check_port

logger = logging.getLogger(__name__)


class ServiceProcess:
    """Manages a single service process lifecycle."""

    def __init__(
        self,
        name: str,
        executable: str,
        args: list[str] | None = None,
        env: dict[str, str] | None = None,
        port: int | None = None,
        health_endpoint: str | None = None,
        cwd: str | None = None,
        log_dir: str | None = None,
        process_name: str | None = None,
    ) -> None:
        self.name = name
        self.executable = executable
        self.args = args or []
        self.env = env or {}
        self.port = port
        self.health_endpoint = health_endpoint
        self.cwd = cwd
        self.process_name = process_name or os.path.basename(executable)
        self.log_dir = Path(log_dir or os.environ.get("TEMP", "/tmp"))
        self._process: subprocess.Popen | None = None
        self._started_at: datetime | None = None

    @property
    def pid(self) -> int | None:
        return self._process.pid if self._process and self._process.returncode is None else None

    @property
    def running(self) -> bool:
        if self._process and self._process.returncode is None:
            return True
        return self._find_existing() is not None

    @property
    def uptime(self) -> str:
        if not self._started_at:
            return "N/A"
        delta = datetime.now(timezone.utc) - self._started_at
        seconds = int(delta.total_seconds())
        hours, remainder = divmod(seconds, 3600)
        minutes, secs = divmod(remainder, 60)
        if hours > 0:
            return f"{hours}h {minutes}m {secs}s"
        elif minutes > 0:
            return f"{minutes}m {secs}s"
        return f"{secs}s"

    def _find_existing(self) -> psutil.Process | None:
        for proc in psutil.process_iter(["pid", "name", "cmdline"]):
            try:
                if self.process_name.lower() in proc.info["name"].lower():
                    return proc
                cmdline = " ".join(proc.info.get("cmdline") or [])
                if self.process_name.lower() in cmdline.lower():
                    return proc
            except (psutil.NoSuchProcess, psutil.AccessDenied):
                continue
        return None

    async def start(self, timeout: float = 30.0) -> bool:
        if self.running:
            logger.info("%s is already running", self.name)
            return True

        executable = self.executable
        if not os.path.exists(executable):
            which_result = subprocess.run(
                ["where" if sys.platform == "win32" else "which", executable],
                capture_output=True, text=True, timeout=5,
            )
            if which_result.returncode != 0:
                logger.error("Executable not found: %s", executable)
                return False
            executable = which_result.stdout.strip().split(chr(10))[0]

        try:
            combined_env = os.environ.copy()
            combined_env.update(self.env)
            log_file = self.log_dir / f"ai-core-{self.name}.out.log"
            err_file = self.log_dir / f"ai-core-{self.name}.err.log"

            with open(log_file, "w") as out_f, open(err_file, "w") as err_f:
                self._process = subprocess.Popen(
                    [executable, *self.args],
                    env=combined_env,
                    cwd=self.cwd or os.path.dirname(executable),
                    stdout=out_f,
                    stderr=err_f,
                    creationflags=subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0,
                )

            self._started_at = datetime.now(timezone.utc)

            if self.port:
                for _ in range(int(timeout * 2)):
                    if await check_port("127.0.0.1", self.port, timeout=0.5):
                        logger.info("%s started on port %d", self.name, self.port)
                        return True
                    if self._process.poll() is not None:
                        logger.error("%s exited (code: %d)", self.name, self._process.returncode)
                        return False
                    await asyncio.sleep(0.5)
                logger.warning("%s started but port %d not reachable", self.name, self.port)
                return False
            return True
        except (OSError, subprocess.TimeoutExpired) as e:
            logger.error("Failed to start %s: %s", self.name, e)
            return False

    async def stop(self, force: bool = False) -> bool:
        proc = self._process
        if proc is None or proc.returncode is not None:
            proc = self._find_existing()
            if proc is None:
                logger.info("%s is not running", self.name)
                return True
        try:
            if sys.platform == "win32":
                proc.terminate() if not force else proc.kill()
            else:
                proc.send_signal(signal.SIGTERM if not force else signal.SIGKILL)
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=3)
            self._process = None
            self._started_at = None
            return True
        except (OSError, psutil.NoSuchProcess) as e:
            logger.error("Failed to stop %s: %s", self.name, e)
            return False

    async def health_check(self) -> dict[str, Any]:
        is_running = self.running
        port_open = False
        if self.port:
            port_open = await check_port("127.0.0.1", self.port)
        return {
            "name": self.name,
            "running": is_running,
            "port": self.port,
            "port_open": port_open,
            "pid": self.pid,
            "uptime": self.uptime if is_running else "N/A",
            "healthy": is_running and (not self.port or port_open),
        }

    def get_logs(self, lines: int = 50) -> str:
        log_file = self.log_dir / f"ai-core-{self.name}.out.log"
        if not log_file.exists():
            return ""
        try:
            with open(log_file) as f:
                all_lines = f.readlines()
            return "".join(all_lines[-lines:])
        except (OSError, IOError):
            return ""
