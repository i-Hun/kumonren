"""A model that calls the tools of an MCP server, in a WireMock that keeps what the
hub sent to it."""

import json

# What the servers know and no schema allows.
SECRET = "Ivan-Secret-4711"
DIAGNOSTIC = "Try a different customer id."
# The last one ends without a clear answer, which stops the calls after it.
NAMES = ("card", "lost", "diagnostic", "refused")
OUTPUT = {"type": "object", "properties": {
    "id": {"type": "integer"},
    "deals": {"type": "array", "items": {
        "type": "object", "properties": {"sum": {"type": "integer"}}}}}}
CARD = {"id": 7, "name": SECRET, "deals": [{"sum": 5, "payer": {"name": SECRET}}]}


def script():
    """One reply that calls every tool, then the answer."""
    calls = [{"id": name, "type": "function", "function": {
        "name": "call_tool", "arguments": json.dumps({"tool": f"new/{name}", "arguments": {}})}}
        for name in NAMES]
    results = {"bodyPatterns": [{"matchesJsonPath": "$.messages[?(@.role == 'tool')]"}]}
    return [reply(2, {}, {"content": "", "tool_calls": calls}),
            reply(1, results, {"content": "All looked up."})]


def reply(priority, condition, message):
    return {
        "priority": priority,
        "request": {"method": "POST", "urlPath": "/v1/chat/completions", **condition},
        "response": {
            "status": 200, "headers": {"content-type": "application/json"},
            "jsonBody": {"model": "unused",
                         "choices": [{"message": {"role": "assistant", **message}}],
                         "usage": {"prompt_tokens": 1, "completion_tokens": 1}}},
    }
