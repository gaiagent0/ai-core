# ai-core MCP Server & Agent Hub Architecture

## Overview

A központi AI orchestration réteg a Snapdragon X Elite (vivo2) gépen. Felváltja a régi PowerShell-alapú orchestratort egy modern, **FastMCP-alapú Python MCP Server + Agent Hub** architektúrával.

## Core Principles

1. **NPU-first, cloud-fallback** — minden inference kérés először a helyi NPU-t próbálja (GenieX), majd CPU (Ollama), végül cloud (LiteLLM routing)
2. **MCP-native** — minden szolgáltatás MCP toolokon/resource-ökön keresztül érhető el
3. **Dynamic discovery** — a rendszer automatikusan felderíti a futó inference backendeket
4. **A2A coordination** — Agent-to-Agent kommunikáció más MCP szerverekkel (mem0, searxng, orchestrator, vivo-embed)
5. **Windows ARM64 + WSL2** — kihasználja a Snapdragon X Elite NPU-t Windows alatt

## Architecture Diagram

```
┌─────────────────────────────────────────────────────────────────────┐
│                        ai-core MCP Server                            │
│  ┌─────────────────┐  ┌────────────────────┐  ┌──────────────────┐  │
│  │   FastMCP API    │  │     Agent Hub       │  │   FastAPI REST   │  │
│  │   @tool          │  │   • discovery       │  │   /api/*         │  │
│  │   @resource      │  │   • smart router    │  │   /ws/*          │  │
│  │   @prompt        │  │   • A2A coord       │  │   health/metrics │  │
│  └────────┬─────────┘  └──────────┬──────────┘  └────────┬─────────┘  │
│           │                       │                       │           │
│           ▼                       ▼                       ▼           │
│  ┌──────────────────────────────────────────────────────────────┐    │
│  │                    Service Layer                              │    │
│  │  ┌────────┐ ┌────────┐ ┌────────┐ ┌─────────┐ ┌──────────┐  │    │
│  │  │ GenieX │ │ Genie  │ │ Ollama │ │ Foundry │ │ llama.cpp│  │    │
│  │  │ (NPU)  │ │(C++ NPU)│ │ (CPU)  │ │(NPU SDK)│ │ (CPU)   │  │    │
│  │  └────┬───┘ └───┬────┘ └───┬────┘ └────┬────┘ └────┬─────┘  │    │
│  │       │         │          │           │           │         │    │
│  │       ▼         ▼          ▼           ▼           ▼         │    │
│  │  ┌──────────────────────────────────────────────────────┐    │    │
│  │  │           LiteLLM Proxy (WSL2)                        │    │    │
│  │  │   NPU → Ollama → Groq → Gemini → OpenRouter           │    │    │
│  │  └──────────────────────────────────────────────────────┘    │    │
│  └──────────────────────────────────────────────────────────────┘    │
│           │                                                          │
│           ▼                                                          │
│  ┌──────────────────────────────────────────────────────────────┐    │
│  │         MCP Client Connections (A2A Agent Hub)                │    │
│  │  ┌──────────┐ ┌───────────┐ ┌────────────┐ ┌────────────┐  │    │
│  │  │ mem0-mcp │ │searxng-mcp│ │orchestrator│ │ vivo-embed │  │    │
│  │  │ (memory) │ │ (search)  │ │ (Proxmox)  │ │ (RAG)      │  │    │
│  │  └──────────┘ └───────────┘ └────────────┘ └────────────┘  │    │
│  └──────────────────────────────────────────────────────────────┘    │
└─────────────────────────────────────────────────────────────────────┘
```

## Service Inventory

| Service | Type | Port | Protocol | Location | NPU? |
|---------|------|------|----------|----------|------|
| **GenieX** | NPU Inference | 18181 | HTTP REST | Windows | ✅ |
| **GenieAPIService** | C++ Genie API | 8912 | HTTP REST | Windows | ✅ |
| **Foundry Local** | Azure AI Foundry SDK | 5272 | HTTP REST | Windows | ✅ |
| **Ollama** | CPU Inference | 11434 | HTTP REST | Windows | ❌ |
| **llama.cpp** | CPU Inference (MTP) | 8080 | HTTP REST | Windows | ❌ |
| **LiteLLM** | AI Proxy/Gateway | 4000 | OpenAI API | WSL2 | → routing |

## MCP Server Endpoints

### Tools (`@tool`)
| Tool | Description |
|------|-------------|
| `service_list` | List all discovered services and their status |
| `service_status` | Get detailed status of a specific service |
| `service_start` | Start a service by name |
| `service_stop` | Stop a service by name |
| `service_restart` | Restart a service |
| `infer` | Send inference request with smart routing |
| `infer_direct` | Send inference to a specific backend |
| `discover_providers` | Force re-discovery of available providers |
| `agent_query` | Query connected MCP agent (mem0, searxng, etc.) |

### Resources (`@resource`)
| Resource | Description |
|----------|-------------|
| `service://{name}/status` | Service status and metrics |
| `service://{name}/logs` | Recent log output |
| `service://{name}/config` | Service configuration |
| `system://metrics` | System resource metrics |
| `system://providers` | All discovered providers |

### Prompts (`@prompt`)
| Prompt | Description |
|--------|-------------|
| `system-status` | Complete system status report |
| `inference-plan` | Smart inference routing plan for a model/task |

## Agent Hub (A2A)

The Agent Hub provides a unified interface to multiple MCP servers:

```
ai-core Agent Hub → mem0-mcp (memory/context)
                 → searxng-mcp (web search)
                 → orchestrator-mcp (Proxmox orchestration)
                 → vivo-embed (Hungarian RAG/embedding)
```

## Smart Inference Routing

```
User Request
    │
    ▼
┌─────────────────────────┐
│  Capability Assessment   │
│  - Model requirements    │
│  - Speed vs quality      │
│  - NPU compatibility     │
└──────────┬──────────────┘
           │
    ┌──────┴──────┐
    ▼             ▼
NPU Available?   CPU/Cloud
    │
    ├── GenieX (Qwen3-4B-NPU)  ← fastest, lowest power
    ├── Foundry (Qwen2.5-7B)   ← higher quality NPU
    ├── Genie (Llama3.1-8B)    ← highest quality NPU
    │
    └── fallback → Ollama → LiteLLM → Groq/Gemini
```

## Technology Stack

| Component | Technology | Version |
|-----------|-----------|---------|
| MCP Server | FastMCP | ≥0.6 |
| REST API | FastAPI + uvicorn | ≥0.110 |
| Config | PyYAML | ≥6.0 |
| HTTP Client | httpx | ≥0.27 |
| Process | psutil | ≥5.9 |
| Async | asyncio | stdlib |
| MCP Client | mcp (Python SDK) | ≥1.0 |

## Migration Path

1. ✅ Python csomag struktúra létrehozása
2. ✅ Szolgáltatás réteg implementálása (GenieX, Genie, Ollama, Foundry, LiteLLM, llama.cpp)
3. ✅ MCP Server + Agent Hub implementáció
4. ✅ Dinamikus discovery és routing
5. ⬜ Integráció a meglévő control-center frontenddel
6. ⬜ Legacy PowerShell orchestrator kivezetése
