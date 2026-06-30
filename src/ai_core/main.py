"""ai-core CLI."""
from __future__ import annotations
import argparse, asyncio, logging, sys
from ai_core import __version__
from ai_core.hub.discovery import get_registry
logger = logging.getLogger("ai_core")

def setup_logging(v=False):
    logging.basicConfig(level=logging.DEBUG if v else logging.INFO,
                        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s")

async def status():
    r = get_registry()
    st = await r.status_all()
    print("\n=== ai-core Status ===\n")
    for n, s in st.items():
        print(f"  {s}")
        if s.models: print(f"    Models: {s.models[:3]}")
        print()

async def discover():
    r = get_registry()
    d = await r.discover()
    print("\n=== Discovery ===\n")
    if not d: print("  No services.")
    else:
        for n, p in d.items(): print(f"  {n} -> port {p.port}")

async def serve(args):
    from ai_core.mcp_server import create_server
    s = create_server()
    print(f"ai-core v{__version__} MCP Server")
    if args.http:
        await s.run_http_server(host=args.host or "127.0.0.1", port=args.port or 8000)
    else:
        await s.run_stdio_async()

def main():
    p = argparse.ArgumentParser(desc="ai-core MCP Server")
    p.add_argument("--version", action="version", version=f"ai-core v{__version__}")
    p.add_argument("cmd", nargs="?", choices=["status","discover"])
    p.add_argument("--http", action="store_true")
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8000)
    p.add_argument("-v","--verbose", action="store_true")
    a = p.parse_args()
    setup_logging(a.verbose)
    try:
        if a.cmd == "status": asyncio.run(status())
        elif a.cmd == "discover": asyncio.run(discover())
        else: asyncio.run(serve(a))
    except KeyboardInterrupt: print("Stop.")
    except Exception as e:
        print(f"Error: {e}", file=sys.stderr)
        sys.exit(1)

if __name__ == "__main__": main()
