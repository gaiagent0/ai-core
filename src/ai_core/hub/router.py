"""Inference router."""
from __future__ import annotations
import logging
from typing import Any, NamedTuple
from ai_core.hub.discovery import ServiceRegistry
logger = logging.getLogger(__name__)

class Tier(NamedTuple):
    priority: int
    name: str
    services: list[str]

TIERS = [Tier(10, "npu", ["geniex","genie","foundry"]),
         Tier(20, "cpu", ["ollama","llamacpp"]),
         Tier(30, "gateway", ["litellm"])]

class InferenceRouter:
    def __init__(self, reg: ServiceRegistry):
        self._reg = reg

    async def best(self, hint=None, npu=False, cloud=False):
        st = await self._reg.status_all()
        ok = self._reg.get_healthy(st)
        if not ok:
            return None
        ts = TIERS
        if npu: ts = [t for t in ts if t.name == "npu"]
        if cloud: ts = [t for t in ts if t.name == "gateway"]
        for t in ts:
            for n in t.services:
                if n in ok:
                    if hint:
                        s = self._reg.get(n)
                        if s:
                            ms = await s.list_models()
                            if ms and not any(hint.lower() in m.lower() for m in ms):
                                continue
                    return self._reg.get(n)
        return None

    async def route(self, messages, model="default", temperature=0.7, max_tokens=2048, prefer_npu=True) -> dict:
        if prefer_npu:
            s = await self.best(hint=model, npu=True)
            if s:
                r = await s.infer(model=model, messages=messages, temperature=temperature, max_tokens=max_tokens)
                if "error" not in r: return r
        s = await self.best(hint=model)
        if s:
            r = await s.infer(model=model, messages=messages, temperature=temperature, max_tokens=max_tokens)
            if "error" not in r: return r
        s = await self.best(cloud=True)
        if s:
            r = await s.infer(model=model, messages=messages, temperature=temperature, max_tokens=max_tokens)
            if "error" not in r: return r
        return {"error": "All backends failed", "status": "no_backend"}

    def plan(self, statuses) -> list[dict]:
        p = []
        for t in sorted(TIERS, key=lambda x: x.priority):
            sv = []
            for n in t.services:
                s = statuses.get(n)
                sv.append({"name": n, "available": s.healthy if s else False})
            p.append({"tier": t.name, "services": sv, "available": any(x["available"] for x in sv)})
        return p
