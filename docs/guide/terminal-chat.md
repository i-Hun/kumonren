# Full-screen terminal chat

Sign in with `kumonren login URL`, then run `kumonren chat --tui` in a POSIX terminal that supports the alternate screen. When running from source, use `gleam run -- login URL` and `gleam run -- chat --tui` from `apps/cli`. Both input and output must be attached to a terminal. For scripts and pipes, keep using `kumonren chat` without `--tui`.

The opening view shows the latest conversation in your scope. Pass a name to open a specific conversation, `--team NAME` to start in a team, or `--model NAME` to select the model for a new conversation. Type a message and press Enter to send it. Replies appear as they arrive.

- `/list` shows the first page of conversations. `/open NAME` opens a personal conversation, and `/open NAME --team TEAM` opens a team conversation.
- `/new [NAME]` starts a conversation in the scope you launched with. Add `--team TEAM` with a name to start in another team. A new conversation is stored when you send its first message.
- `/cards` shows titles and statuses on the current conversation's personal or team board. It does not edit cards. `/chat` returns to the transcript.
- `/up` and `/down` scroll the view. `/help` lists the commands. The transcript shows recent history, and long lines or lists can be shortened to fit.
- An approval shows what is waiting and asks you to type `y` to allow it once or `n` to deny it, then press Enter. No approval is selected by default. Input from before the prompt does not answer it. If the arguments are shortened, review the full request before allowing it.
- Wait for the current turn before sending another message. `/stop` asks the hub to stop it. `/quit` leaves, after any running turn has settled; Ctrl+C leaves the interface immediately without stopping the hub turn.

## Offline smoke test

From the repository root, with the [pinned tools](../../CONTRIBUTING.md#set-up) installed:

```sh
(cd apps/cli && gleam export erlang-shipment)
python3 test/scenarios/cli_tui/run.py
```

The test runs the shipped CLI in a real pseudo-terminal against a loopback Hub fixture. It does not need a real Hub, credentials, database, or model. It also runs piped line chat independently. The smoke accepts a single case name; `python3 test/scenarios/cli_tui/run.py --help` lists the cases.
