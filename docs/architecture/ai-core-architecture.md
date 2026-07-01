# ai-core Architecture

## Overview

**ai-core v2.0.0** is a unified AI orchestration layer for the Snapdragon X Elite (vivo2) homelab.
It provides a FastMCP-based MCP Server and Agent Hub for managing local LLM inference,
service discovery, and Agent-to-Agent (A2A) coordination.

---

## Architecture Diagram

```
┌──────────────────────────────────────────────────────────────┐
│                    ai-core v2.0.0 MCP Server                   │
│                                                            │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐  │
│  │  FastMCP  │  │  Agent   │  │ Service  │  │ Inference │  │
│  │   API     │  │   Hub    │  │ Registry │  │  Router   │  │
│  │  (MCP)    │  │  (A2A)   │  │          │  │           │  │
│  └────┬─────┘  └────┬─────┘  └────┬─────┘  └────┬──────┘  │
│       │             │             │             │          │
│       └─────────────┴─────────────┴─────────────┘          │
│                          │                                  │
│              ┌───────────┴───────────┐                      │
│              │    FastAPI REST (:5757)│                      │
│              │   (Control Center v6) │                      │
│              └───────────────────────┘                      │
└──────────────────────────────────────────────────────────────┘
         │                    │                    │
    ┌────┴────┐         ┌────┴────┐         ┌────┴────┐
    │ Windows  │         │  WSL2   │         │ Proxmox │
    │  Native  │         │  Docker │         │ Remote  │
    └──────────┘         └─────────┘         └─────────┘
```

---

## Service Inventory (2026-07-01)

| Service | Port | Type | Status | Location | Notes |
|---------|------|------|--------|----------|-------|
| **GenieX** | 18181 | inference | ✅ active | Windows native | NPU: Qwen3-4B, v0.3.13 |
| **Ollama** | 11434 | inference | ✅ active | Windows native | CPU: qwen3, gemma4, bge-m3 |
| **LiteLLM** | 4001 | gateway | ✅ active | WSL2 Docker | LLM proxy, PostgreSQL backend |
| **Foundry** | 5272 | inference | ⛔ inactive | Windows native | Python bridge, SDK 1.2.3, rarely used |
| **llama.cpp** | 8080 | inference | ⛔ inactive | Windows native | CPU: Qwen3-8B, MTP models |

**Removed (2026-07-01 cleanup):**
- GenieAPIService (:8912) — replaced by GenieX
- Bifrost (:4002) — removed 2026-06-21
- venv-foudry — x64 emulated, NPU inaccessible

---

## Agent Hub (A2A)

The Agent Hub connects to external MCP servers for specialized capabilities:

| Agent | MCP Server | Purpose |
|-------|------------|---------|
| **mem0** | mem0-mcp (CT305:8008) | Memory management |
| **searxng** | searxng-mcp (CT305:8080) | Web search |
| **orchestrator** | proxmox-mcp (CT150:8011) | Proxmox orchestration |
| **vivo-embed** | rag-mcp (WSL2:7272) | RAG / embeddings |

---

## Control Center Integration

The Control Center (FastAPI, port 5757) provides 4 ai-core integration endpoints:

| Endpoint | Purpose |
|----------|---------|
| `/api/ai-core/status` | Service registry status with graceful fallback |
| `/api/ai-core/infer` | Proxy inference through ai-core router |
| `/api/ai-core/agents` | List connected MCP agents |
| `/api/ai-core/routing-plan` | Get inference routing plan (NPU→CPU→Cloud) |

---

## Smart Inference Routing

```
Request → GenieX (NPU) ──OK──→ Response
              │
              └──Fallback──→ Ollama (CPU) ──OK──→ Response
                                  │
                                  └──Fallback──→ LiteLLM (Cloud) → Response
```

1. **NPU Tier** (priority 10): GenieX (fastest, no tool-calling)
2. **CPU Tier** (priority 20): Ollama, llama.cpp (tool-calling ✅)
3. **Gateway Tier** (priority 30): LiteLLM → OpenRouter (cloud fallback)

---

## Docker Stack (WSL2)

A unified docker-compose.yml manages all WSL2 services:

| Service | Port | Image |
|---------|------|-------|
| LiteLLM | 4001 | ghcr.io/berriai/litellm:main-stable |
| Open WebUI | 8091 | ghcr.io/open-webui/open-webui:v0.9.6 |
| LibreChat | 3080 | librechat/librechat:latest |
| MongoDB | — | mongo:7 |
| Meilisearch | — | getmeili/meilisearch:v1.12 |

Network: `wsl2_default` (external)
Location: `~/ai-platform-os/infra/wsl2/docker-compose.yml`

---

## Key Design Decisions

1. **NPU-first**: local inference prioritized, cloud as last resort
2. **MCP-native**: all tools/resources/prompts via Model Context Protocol
3. **Graceful fallback**: if ai-core not installed, Control Center works without it
4. **Dynamic discovery**: services auto-detected via port scanning
5. **Single unified compose**: all WSL2 Docker services in one file (merged 2026-07-01)

---

## Repository

- GitHub: https://github.com/gaiagent0/ai-core
- Changelog: git log
- Issue tracker: GitHub Issues
