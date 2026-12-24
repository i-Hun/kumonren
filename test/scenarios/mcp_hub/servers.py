"""Two MCP servers in one WireMock that count what reaches them: `/new` speaks
2026-07-28, `/old` speaks 2025-11-25 and gives a session to whoever asks."""

import json

NEW, OLD = "2026-07-28", "2025-11-25"
HOST = "http://mcp-servers:8080"


def server(path, protocol, tools):
    """The text to publish. `tools` are names and modes."""
    return json.dumps({
        "url": f"{HOST}/{path}", "protocol": protocol, "description": "Customers",
        "tools": [{"name": name, "description": f"The tool {name} for customers",
                   "input_schema": {"type": "object"}, "mode": mode}
                  for name, mode in tools.items()],
    })


def stub(path, method, response, tool=None):
    body = [{"matchesJsonPath": f"$[?(@.method == '{method}')]"}]
    if tool:
        body.append({"matchesJsonPath": f"$.params[?(@.name == '{tool}')]"})
    return {"priority": 1 if tool else 5, "response": response,
            "request": {"method": "POST", "urlPath": f"/{path}", "bodyPatterns": body}}


def result(value, **more):
    text = json.dumps({"jsonrpc": "2.0", "id": "ID", "result": value})
    return {"status": 200, "body": text.replace('"ID"', "{{jsonPath request.body '$.id'}}"),
            **more, "headers": {"content-type": "application/json", **more.get("headers", {})}}


def worked(tool, **more):
    return result({"resultType": "complete",
                   "content": [{"type": "text", "text": f"{tool} worked"}]}, **more)


def stubs():
    about = {"capabilities": {"tools": {}}, "serverInfo": {"name": "counter", "version": "1"}}
    session = {"mcp-session-id": "s-{{randomValue length=16 type='ALPHANUMERIC'}}"}
    calls = [stub(path, "tools/call", worked(tool), tool)
             for path in ("new", "old") for tool in ("find", "drop")]
    return calls + [
        stub("new", "server/discover", result({
            "supportedVersions": [NEW], "resultType": "complete", "ttlMs": 0,
            "cacheScope": "private", **about})),
        stub("old", "initialize", result({"protocolVersion": OLD, **about}, headers=session)),
        stub("old", "notifications/initialized", {"status": 202}),
        stub("new", "tools/call", {"status": 503}, "busy"),
        stub("new", "tools/call", {"fault": "CONNECTION_RESET_BY_PEER"}, "broken"),
        stub("new", "tools/call", worked("slow", fixedDelayMilliseconds=8000), "slow"),
        {"response": {"status": 200}, "request": {"method": "DELETE", "urlPath": "/old"}},
    ]
