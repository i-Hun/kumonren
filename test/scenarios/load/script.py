"""What each turn of the run does and how long that takes: the model, the launcher and the
judge follow the same script."""

import re

MARKER = re.compile(r"load-[0-9a-f]{16}")
PROMPT_TOKENS, COMPLETION_TOKENS = 100, 10

# How long each part of a turn takes by the script. The judge takes this time away from
# the time of a turn, so it is written down once.
FIRST_BYTE = 0.8
TOOL_CALL = 0.2
ANSWER = 4.0
START = 0.5
COMMAND = 0.3
PIECES = 40
LOOKUP = 0.2
# The tool of the MCP server, and what makes the hub find it.
SERVER, TOOL = "tools", "lookup"
ABOUT = "Looks up the record of a marker"
# The tool that each request of a turn gets back, and None for the answer. No list of
# servers is given to a model: it finds a tool, reads its arguments and calls it.
STEPS = {
    "personal": ("tasks", "bash", "find_tools", "describe_tool", "call_tool", None),
    "team": ("bash", None),
}


def scripted_seconds(kind, starts):
    """What a turn waits for its model, its sandbox and the MCP server. `starts`: it had to
    start a sandbox."""
    model = sum(FIRST_BYTE + (TOOL_CALL if tool else ANSWER) for tool in STEPS[kind])
    return (model + COMMAND + (START if starts else 0)
            + (LOOKUP if "call_tool" in STEPS[kind] else 0))


def answer_text(marker, seen):
    filler = " ".join(f"word{number}" for number in range(60))
    return f"Answer to {marker}. {filler}. Seen: {' '.join(seen)} End."
