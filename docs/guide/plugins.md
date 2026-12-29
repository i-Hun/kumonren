# Plugins, local MCP servers and hooks

Your own agent can get more tools from files in its sandbox, without a new image. Put one directory for each plugin under `.kumonren/plugins/` in the sandbox, with a `plugin.json`:

```json
{
  "tools": [
    {
      "name": "greet",
      "description": "Greets a person.",
      "parameters": {"type": "object", "properties": {"name": {"type": "string"}}},
      "command": "python3 greet.py"
    }
  ],
  "mcp_servers": {"notes": {"command": "python3 server.py"}},
  "hooks": {"before_tool": {"command": "python3 check.py"}}
}
```

Each part is optional. Commands run in the directory of the plugin. You can ask your agent to write these files. They take effect from your next message.

- **A command tool** reads its arguments as JSON on standard input and prints its answer. The agent knows it as `plugin__tool`.
- **An MCP server** speaks over standard input and output. It is started again for every call, so it keeps nothing between calls. Its tools are `plugin__server__tool`. A server that does not give all its tools is named to your agent. One that was slow not to answer is not waited for on every turn: it is asked again after an hour or, briefly, after a change of a file of the plugin.
- **A hook** is asked before every tool call. It reads `{"tool": "...", "arguments": {...}}` and prints nothing to allow the call, `{"block": "why"}` to refuse it, or `{"arguments": {...}}` to change it. What it writes to standard error does not count. A hook that fails blocks the call, but `read`, `write` and `edit` still work on files under `.kumonren/plugins/`, so your agent can repair it or disable the plugin. With a hook, your agent cannot use `call_tools` and `run_script`.

If a `plugin.json` cannot be read, is over 16 KB or belongs to an eleventh plugin, every call but `read`, `write` and `edit` is blocked until you fix it or write its `plugin.json` empty, which disables that plugin.

Plugins and hooks are **not** there when the sandbox cannot be read at the start of a turn, or while another conversation has your files.

An answer of a plugin that is too long loses its middle, as of any tool.

The programs have the files and the network of your sandbox. A hook helps you to keep your agent to your own rules, but your agent can change the hook. What must not happen at all is a matter for rights and [approvals](approvals.md).
