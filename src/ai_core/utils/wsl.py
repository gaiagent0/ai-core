"""WSL2 integration — command execution, file access, IP detection."""

from __future__ import annotations

import asyncio
import logging
import os
import shlex
import shutil
import subprocess
from typing import Any

logger = logging.getLogger(__name__)


class WslRunner:
    """Execute commands inside WSL2 and return results."""

    def __init__(self, distribution: str = "Ubuntu") -> None:
        self.distribution = distribution
        self._wsl_exe = self._find_wsl()

    def _find_wsl(self) -> str:
        candidates = [
            "wsl.exe",
            os.path.expandvars("%SystemRoot%\System32\wsl.exe"),
            "C:\Windows\System32\wsl.exe",
        ]
        for c in candidates:
            if os.path.exists(c) or shutil.which(c):
                return c
        return "wsl.exe"

    async def run(self, command: str, timeout: float = 30.0, env: dict[str, str] | None = None) -> subprocess.CompletedProcess:
        cmd = [self._wsl_exe, "-d", self.distribution, "--"] + shlex.split(command)
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            env=env,
        )
        try:
            stdout, stderr = await asyncio.wait_for(proc.communicate(), timeout=timeout)
        except asyncio.TimeoutError:
            proc.kill()
            await proc.wait()
            raise TimeoutError(f"WSL command timed out: {command}") from None
        return subprocess.CompletedProcess(
            args=cmd, returncode=proc.returncode or 0,
            stdout=stdout.decode("utf-8", errors="replace"),
            stderr=stderr.decode("utf-8", errors="replace"),
        )

    def windows_to_wsl_path(self, win_path: str) -> str:
        if len(win_path) >= 2 and win_path[1] == ":":
            drive = win_path[0].lower()
            rest = win_path[2:].replace("\\", "/")
            return f"/mnt/{drive}{rest}"
        return win_path.replace("\\", "/")


_wsl: WslRunner | None = None


def get_wsl() -> WslRunner:
    global _wsl
    if _wsl is None:
        _wsl = WslRunner()
    return _wsl
