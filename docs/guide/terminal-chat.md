# Full-screen terminal chat

Sign in with `kumonren login URL`, then run `kumonren chat --tui` in a POSIX terminal that supports the alternate screen. When running from source, use `gleam run -- login URL` and `gleam run -- chat --tui` from `apps/cli`. Both input and output must be attached to a terminal. For scripts and pipes, keep using `kumonren chat` without `--tui`.

The opening view shows the latest conversation in your scope. Pass a name to open a specific conversation, `--team NAME` to start in a team, or `--model NAME` to select the model for a new conversation. Type a message and press Enter to send it. Replies appear as they arrive.

- `/list` shows the first page of conversations. `/open NAME` opens a personal conversation, and `/open NAME --team TEAM` opens a team conversation.
- `/new [NAME]` starts a conversation in the scope you launched with. Add `--team TEAM` with a name to start in another team. A new conversation is stored when you send its first message.
- `/cards` shows titles and statuses on the current conversation's personal or team board. It does not edit cards. `/chat` returns to the transcript.
- `/up` and `/down` scroll the view by a page. `/help` lists the commands. Long lines continue on the next row and are wrapped again when you resize the window. When there is more than fits, the second row says which rows you see, such as `Rows 4-25 of 68`. Symbols, emoji and East Asian characters are given two columns each, so such text can wrap before the edge. An opened conversation shows its last 10 messages, and the view keeps the latest 2,000 lines.
- An approval shows what is waiting and asks you to type `y` to allow it once or `n` to deny it, then press Enter. No approval is selected by default. Input from before the prompt does not answer it. The terminal does not shorten the request: a long one opens at its start, and `/down` shows the rest before you answer.
- Wait for the current turn before sending another message. `/stop` asks the hub to stop it. `/quit` leaves, after any running turn has settled; Ctrl+C leaves the interface immediately without stopping the hub turn.

## Offline smoke test

From the repository root, with the [pinned tools](../../CONTRIBUTING.md#set-up) installed:

```sh
(cd apps/cli && gleam export erlang-shipment)
python3 test/scenarios/cli_tui/run.py
```

The test runs the shipped CLI in a real pseudo-terminal against a loopback Hub fixture. It does not need a real Hub, credentials, database, or model. It also runs piped line chat independently. The smoke accepts a single case name; `python3 test/scenarios/cli_tui/run.py --help` lists the cases.
