"""An MCP server with a repository of two files, in WireMock. Its tools have the
names and the fields of the server of GitLab, which speaks 2025-11-25 and wants a
key. Kumonren knows none of them."""

import json

KEY = "Bearer key-of-code"
FILES = {
    "price.py": "def total(prices):\n    return sum(prices) - 1\n",
    "test_price.py": "from price import total\n\nassert total([1, 2]) == 3\nprint(\"tests pass\")\n",
}
FIXED = "def total(prices):\n    return sum(prices)\n"


def tool(name, description, fields, **hints):
    return {"name": name, "description": description, "annotations": hints,
            "inputSchema": {"type": "object", "required": fields,
                            "properties": {field: {"type": "string"} for field in fields}}}


TOOLS = [
    tool("list_repository_tree", "List the files of a repository", ["project_id"],
         readOnlyHint=True),
    tool("get_repository_file", "Read a file of a repository",
         ["project_id", "file_path"], readOnlyHint=True),
    tool("add_commit", "Commit files to a branch",
         ["project_id", "branch", "start_branch", "commit_message", "actions"]),
    tool("save_merge_request", "Open or change a merge request",
         ["project_id", "source_branch", "target_branch", "title"], readOnlyHint=False),
    tool("get_pipeline", "See how the tests of a branch went", ["project_id", "ref"],
         readOnlyHint=True),
    tool("create_note", "Write under a merge request",
         ["project_id", "merge_request_iid", "body"]),
    tool("delete_branch", "Delete a branch", ["project_id", "branch"], destructiveHint=True),
]


def stub(method, response, priority=5, **parameters):
    paths = [f"$[?(@.method == '{method}')]"]
    if "name" in parameters:
        paths.append(f"$.params[?(@.name == '{parameters['name']}')]")
    if "file" in parameters:
        paths.append(f"$.params.arguments[?(@.file_path == '{parameters['file']}')]")
    return {"priority": priority, "response": response, "request": {
        "method": "POST", "urlPath": "/mcp",
        "headers": {"authorization": {"equalTo": KEY}},
        "bodyPatterns": [{"matchesJsonPath": path} for path in paths]}}


def result(value, **headers):
    text = json.dumps({"jsonrpc": "2.0", "id": "ID", "result": value})
    return {"status": 200, "transformers": ["response-template"],
            "headers": {"content-type": "application/json", **headers},
            "body": text.replace('"ID"', "{{jsonPath request.body '$.id'}}")}


def says(text):
    return result({"content": [{"type": "text", "text": text}]})


def stubs():
    tree = json.dumps([{"path": path, "type": "blob"} for path in FILES])
    return [
        stub("initialize", result(
            {"protocolVersion": "2025-11-25", "capabilities": {"tools": {}},
             "serverInfo": {"name": "code", "version": "1"}}, **{"mcp-session-id": "s1"})),
        stub("notifications/initialized", {"status": 202}),
        stub("tools/list", result({"tools": TOOLS})),
        stub("tools/call", says(tree), name="list_repository_tree"),
        *(stub("tools/call", says(text), name="get_repository_file", file=path)
          for path, text in FILES.items()),
        stub("tools/call", says('{"id":"c0ffee"}'), name="add_commit"),
        stub("tools/call", says('{"iid":7,"web_url":"http://code/7"}'),
             name="save_merge_request"),
        # The tests are not over when the agent looks for the first time.
        {**stub("tools/call", says('{"status":"running"}'), name="get_pipeline"),
         "scenarioName": "tests", "requiredScenarioState": "Started", "newScenarioState": "over"},
        {**stub("tools/call", says('{"status":"success"}'), name="get_pipeline"),
         "scenarioName": "tests", "requiredScenarioState": "over"},
        stub("tools/call", says('{"id":1}'), name="create_note"),
        {"priority": 9, "request": {"method": "ANY", "urlPath": "/mcp"},
         "response": {"status": 401}},
        {"priority": 5, "request": {"method": "DELETE", "urlPath": "/mcp"},
         "response": {"status": 200}},
    ]
