"""Agent Hub."""
from __future__ import annotations
import logging
from typing import Any
logger = logging.getLogger(__name__)
try:
    from mcp import ClientSession, StdioServerParameters
    from mcp.client.stdio import stdio_client
    MCP_OK = True
except ImportError:
    MCP_OK = False

class Agent:
    def __init__(self, name, desc="", cmd="", args=None):
        self.name = name
        self.desc = desc
        self.cmd = cmd
        self.args = args or []
        self.connected = False

AGENTS = [
    Agent("mem0", "Memory MCP", "python", ["infra/mcp/mem0-mcp-server.py"]),
    Agent("searxng", "Search MCP", "python", ["infra/mcp/searxng-mcp-server.py"]),
    Agent("orchestrator", "Proxmox MCP", "python", ["infra/mcp/orchestrator-mcp-server.py"]),
    Agent("vivo-embed", "RAG MCP", "python", ["-m", "vivo_embed.api.mcp_server"]),
]

class AgentHub:
    def __init__(self):
        self._sessions = {}

    async def connect_all(self) -> dict[str, bool]:
        if not MCP_OK: return {}
        r = {}
        for a in AGENTS:
            try:
                p = StdioServerParameters(command=a.cmd, args=a.args)
                rd, wr = await stdio_client(p).__aenter__()
                s = await ClientSession(rd, wr).__aenter__()
                await s.initialize()
                self._sessions[a.name] = s
                a.connected = True
                r[a.name] = True
            except Exception as e:
                logger.debug("Cannot connect %s: %s", a.name, e)
                r[a.name] = False
        return r

    async def query(self, agent: str, query: str) -> dict:
        if agent not in self._sessions:
            return {"error": f"{agent} not connected"}
        tm = {"mem0": "search_memories", "searxng": "web_search",
              "orchestrator": "list_vms", "vivo-embed": "search"}
        t = tm.get(agent, "default")
        try:
            r = await self._sessions[agent].call_tool(t, arguments={"query": query})
            return {"agent": agent, "result": str(getattr(r, "content", str(r)))}
        except Exception as e:
            return {"agent": agent, "error": str(e)}

    def list(self) -> list[dict]:
        return [{"name": a.name, "desc": a.desc, "connected": a.connected} for a in AGENTS]

_hub = None
def get_hub():
    global _hub
    if _hub is None:
        _hub = AgentHub()
    return _hub
