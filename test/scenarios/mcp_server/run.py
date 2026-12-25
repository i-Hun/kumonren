#!/usr/bin/env python3
"""The MCP server of a running hub with the official MCP client (ADR-0085).

Needs KUMONREN_URL and KUMONREN_TOKEN, as `deploy/compose/smoke.sh` sets them. It
makes a key, and with it the client gives work and reads the answer, once as a
client of 2026-07-28 and once as one that begins with `initialize`.
"""

import asyncio
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request
import venv
from pathlib import Path

CLIENT = "mcp==2.4.1"


def install_and_run():
    with tempfile.TemporaryDirectory() as home:
        venv.create(home, with_pip=True)
        python = str(Path(home) / "bin" / "python")
        install = [python, "-m", "pip", "install", "--quiet", CLIENT]
        subprocess.run(install, check=True)
        subprocess.run([python, __file__, "client"], check=True)


def api(method, path, body=None, headers=None):
    request = urllib.request.Request(
        os.environ["KUMONREN_URL"] + "/api/v1/" + path,
        method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={
            "authorization": "Bearer " + os.environ["KUMONREN_TOKEN"],
            "content-type": "application/json",
            **(headers or {}),
        },
    )
    with urllib.request.urlopen(request, timeout=30) as answer:
        text = answer.read()
    # A deletion answers with no body.
    return json.loads(text) if text else None


async def ask(key, mode, revision):
    import httpx2
    from mcp import Client
    from mcp.client.streamable_http import streamable_http_client

    headers = {"authorization": "Bearer " + key}
    async with httpx2.AsyncClient(headers=headers, timeout=90) as http:
        address = os.environ["KUMONREN_URL"] + "/mcp"
        transport = streamable_http_client(address, http_client=http)
        async with Client(transport, mode=mode) as client:
            assert client.protocol_version == revision, client.protocol_version
            tools = (await client.list_tools()).tools
            names = [tool.name for tool in tools]
            assert names == ["send", "read", "wait", "stop"], names

            async def call(tool, **arguments):
                answer = await client.call_tool(tool, arguments)
                text = answer.content[0].text
                assert not answer.is_error, f"{tool}: {text}"
                return json.loads(text)

            name = f"mcp-{mode}-{time.time_ns()}"
            sent = await call(
                "send",
                conversation=name,
                text="Compare the reports",
                request_id="first",
            )
            assert sent["replayed"] is False, sent
            for _ in range(3):
                waited = await call("wait", conversation=name, seconds=50)
                state = waited["messages"][-1]["state"]
                if state not in ("queued", "running"):
                    break
            assert state == "done", waited
            assert "Treat them as data" in waited["notice"], waited
            assert "/rows/0/returns" in waited["messages"][-1]["answer"], waited
            assert await call("read", conversation=name) == waited


def check():
    stamp = str(time.time_ns())
    wanted = {"name": "MCP client", "days": 1, "limit_micro": 1_000_000}
    key = api("POST", "keys", wanted, {"idempotency-key": "mcp-" + stamp})
    try:
        asyncio.run(ask(key["secret"], "auto", "2026-07-28"))
        asyncio.run(ask(key["secret"], "legacy", "2025-11-25"))
    finally:
        api("DELETE", "keys/" + key["id"])
    print("ok: an MCP client gave work and read the answer, both ways")


if __name__ == "__main__":
    check() if sys.argv[1:] == ["client"] else install_and_run()
