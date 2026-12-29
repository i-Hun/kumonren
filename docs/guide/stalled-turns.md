# When a turn stops making progress

An engine can keep its lease while doing no work. The conversation warns once and names the last step. **Wait** for work to continue or use **Stop** to end the turn. A new journal entry clears the warning; reopening the conversation, polling, renewing a lease or resending the same batch does not.

The hub checks on its regular two-second pass. It respects command timeouts and bounded model and tool calls. A turn waiting for approval, an answer, delegated work or a scheduled check is not stalled.

After the warning, the hub allows time for late work. If the same engine still holds the turn without progress, the hub ends its claim before another engine can take over. The new engine uses the existing journal, saved answers and tool receipts. Recovery does not reset spending limits, extend task deadlines or reverse Stop.

If a send may have reached its destination but no result was recorded, the hub pauses instead of sending again. It also pauses when the recovery limit is reached. Check the outcome in the other system. Use **Stop** to close the paused turn before deciding whether to send a new message.

## Hub settings

Use the same settings on every hub. Only whole numbers in these ranges are accepted at startup.

| Variable | Default | Range | Meaning |
| --- | ---: | ---: | --- |
| `KUMONREN_STALL_WARN_SECONDS` | 120 | 1–3600 | Seconds without progress before a warning, never before a running tool's deadline |
| `KUMONREN_STALL_GRACE_SECONDS` | 60 | 1–3600 | Seconds from the warning before intervention |
| `KUMONREN_STALL_RECOVERIES` | 2 | 1–5 | Maximum automatic stall recoveries for one turn, across engines and restarts |
