"""Configuration loading - YAML + .env."""

from __future__ import annotations

import os
from pathlib import Path
from typing import Any

import yaml
from dotenv import load_dotenv

PROJECT_ROOT = Path("C:/AI/apps/ai-core").resolve()
CONFIG_DIR = PROJECT_ROOT / "config"


class AiCoreConfig:
    def __init__(self, env_file: str | None = None) -> None:
        if env_file:
            load_dotenv(env_file)
        self.services: dict[str, dict[str, Any]] = {}
        svc_path = CONFIG_DIR / "services.yaml"
        if svc_path.exists():
            with open(svc_path) as f:
                self.services = (yaml.safe_load(f) or {}).get("services", {})

    def env(self, key: str, default: str = "") -> str:
        return os.environ.get(key, default)

    def service_names(self) -> list[str]:
        return list(self.services.keys())


_config: AiCoreConfig | None = None


def get_config() -> AiCoreConfig:
    global _config
    if _config is None:
        _config = AiCoreConfig()
    return _config
