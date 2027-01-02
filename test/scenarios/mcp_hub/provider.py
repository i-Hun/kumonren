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
    """Call the tools, then return an empty answer to trigger one more request."""
    calls = [{"id": name, "type": "function", "function": {
        "name": "call_tool", "arguments": json.dumps({"tool": f"new/{name}", "arguments": {}})}}
        for name in NAMES]
    results = {"bodyPatterns": [{"matchesJsonPath": "$.messages[?(@.role == 'tool')]"}]}
    steps = [
        ("Started", "tool results", reply(1, {}, {"content": "", "tool_calls": calls})),
        ("tool results", "try again", reply(1, results, {"content": ""})),
        ("try again", "Done", reply(1, results, {"content": "All looked up."})),
    ]
    return [mapping | {"scenarioName": "tool diagnostics", "requiredScenarioState": state,
                       "newScenarioState": after} for state, after, mapping in steps]


def verify_turn(stack, turn_id):
    # Imported here: sign_in imports the shared fixtures using its own stack.
    from stack import ask, check, same

    status, text = ask("SCENARIO_PROVIDER_PORT", "GET", "/__admin/requests")
    same(status, 200, "the requests to the provider")
    requests = sorted(json.loads(text)["requests"], key=lambda entry: entry["request"]["loggedDate"])
    same(len(requests), 3, "requests to the provider")
    check(SECRET not in text, "the provider got fields outside the output schema")
    fresh, later = [
        {message["tool_call_id"]: message["content"]
         for message in json.loads(entry["request"]["body"])["messages"]
         if message["role"] == "tool"}
        for entry in requests[1:]
    ]
    check(fresh["card"].startswith('{"deals":[{"sum":5}],"id":7}\n['), "filtered card")
    check(fresh["lost"].startswith("the tool failed. "), "filtered failure")
    check("refused" in fresh, "the JSON-RPC refusal")
    same(fresh["diagnostic"], f"the tool failed: {DIAGNOSTIC}", "the immediate request")
    baseline = f"the tool failed: {fresh['card']}"
    same(later["diagnostic"], baseline, "the next request")
    journal = stack.compose(
        "exec", "-T", "postgres", "psql", "-U", "kumonren", "-XqAt",
        "-v", "ON_ERROR_STOP=1", "-v", f"turn={turn_id}", text="""
        select body from history.event
        where kind = 'tool_result' and turn_id = :'turn'
        order by sequence;
        """,
    )
    stored = {row["call_id"]: row["content"] for row in map(json.loads, journal.splitlines())}
    same(stored["diagnostic"], baseline, "the journaled tool result")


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
