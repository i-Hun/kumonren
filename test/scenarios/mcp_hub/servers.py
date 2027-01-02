"""Two MCP servers in one WireMock that count what reaches them: `/new` speaks
2026-07-28, `/old` speaks 2025-11-25 and gives a session to whoever asks."""

import json

from provider import CARD, DIAGNOSTIC, NAMES, OUTPUT, SECRET

NEW, OLD = "2026-07-28", "2025-11-25"
HOST = "http://mcp-servers:8080"


def server(path, protocol, tools, show_error_text=()):
    """The text to publish. `tools` are names and modes."""
    return json.dumps({
        "url": f"{HOST}/{path}", "protocol": protocol, "key": "shared",
        "description": "Customers",
        "tools": [{"name": name, "description": f"The tool {name} for customers",
                   "input_schema": {"type": "object"}, "mode": mode,
                   "output_schema": OUTPUT if name in NAMES else {"type": "string"},
                   **({"show_error_text": True} if name in show_error_text else {})}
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
    return result(told(f"{tool} worked"), **more)


def told(text, **more):
    return {"resultType": "complete", "content": [{"type": "text", "text": text}], **more}


def refused(message):
    """An error of the protocol, not of the tool."""
    answer = result({})
    body = json.dumps({"jsonrpc": "2.0", "id": "ID",
                       "error": {"code": -32602, "message": message}})
    return answer | {"body": body.replace('"ID"', "{{jsonPath request.body '$.id'}}")}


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
        stub("new", "tools/call",
             result(told(json.dumps(CARD), structuredContent=CARD)), "card"),
        stub("new", "tools/call",
             result(told(f"no deals of {SECRET}", isError=True)), "lost"),
        stub("new", "tools/call",
             result(told(DIAGNOSTIC, isError=True, structuredContent=CARD)), "diagnostic"),
        stub("new", "tools/call", refused(f"{SECRET} is not known"), "refused"),
        stub("new", "tools/call", worked("slow", fixedDelayMilliseconds=8000), "slow"),
        {"response": {"status": 200}, "request": {"method": "DELETE", "urlPath": "/old"}},
    ]
