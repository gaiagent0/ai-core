"""MCP Server (FastMCP)."""
from __future__ import annotations
import json, logging
from ai_core import __version__
from ai_core.hub.agent_hub import get_hub
from ai_core.hub.discovery import get_registry
from ai_core.hub.router import InferenceRouter
logger = logging.getLogger(__name__)

_reg = None
_router = None
_hub = None

def create_server():
    from fastmcp import FastMCP
    global _reg, _router, _hub
    _reg = get_registry()
    _router = InferenceRouter(_reg)
    _hub = get_hub()

    srv = FastMCP("ai-core", version=__version__, description="AI Core MCP Server")

    @srv.tool(name="service_list", description="List services.")
    async def service_list() -> str:
        st = await _reg.status_all()
        return "\n".join(str(s) for s in st.values()) if st else "No services."

    @srv.tool(name="service_status", description="Get service status.")
    async def service_status(name: str) -> str:
        st = await _reg.status_all()
        if name not in st:
            return f"Unknown: {name}"
        return json.dumps(st[name].to_dict(), indent=2)

    @srv.tool(name="service_start", description="Start a service.")
    async def service_start(name: str) -> str:
        s = _reg.get(name)
        if not s: return f"Unknown: {name}"
        ok = await s.start()
        return f"Started {s.display_name}" if ok else f"Failed {s.display_name}"

    @srv.tool(name="service_stop", description="Stop a service.")
    async def service_stop(name: str) -> str:
        s = _reg.get(name)
        if not s: return f"Unknown: {name}"
        ok = await s.stop()
        return f"Stopped {s.display_name}" if ok else f"Failed {s.display_name}"

    @srv.tool(name="infer", description="Route inference.")
    async def infer(messages: list[dict], model="default", temperature=0.7, max_tokens=2048) -> str:
        r = await _router.route(messages=messages, model=model, temperature=temperature, max_tokens=max_tokens)
        if "error" in r: return f"Error: {r['error']}"
        if "choices" in r: return r["choices"][0]["message"]["content"]
        return json.dumps(r)

    @srv.tool(name="discover", description="Scan providers.")
    async def discover() -> str:
        d = await _reg.discover()
        if not d: return "No services."
        return "\n".join(f"  {n} (port {p.port})" for n,p in d.items())

    @srv.tool(name="agent_query", description="Query agent.")
    async def agent_query(agent: str, query: str) -> str:
        r = await _hub.query(agent, query)
        return json.dumps(r)

    @srv.resource(uri="system://status", name="System Status")
    async def system_status() -> str:
        st = await _reg.status_all()
        return json.dumps({n: s.to_dict() for n,s in st.items()}, indent=2)

    return srv
