# ADR-0058: Files of a conversation are in PostgreSQL and named in the message

Status: proposed 2026-12-24. For [#246](https://github.com/i-Hun/kumonren/issues/246). Keeps [ADR-0052](0052-no-object-storage-yet.md) and extends [ADR-0056](0056-images-of-a-turn-in-postgres.md).

## Context
A person wants to attach a table to a question and to download the finished report. A message is text of up to 32000 characters. The agent works with files in a sandbox: a person's own agent has a lasting disk, a turn of a team agent an empty one that is deleted at its end. A download from a disk would have to start its sandbox. Attachments are the first reason to decide about object storage again.

## Decision
1. **The hub keeps the bytes** in `files.file`, under the session. A file never changes. Its id is a digest of the turn, the name and the content, so a repeated upload or a tool call after a crash finds the file that is there.
2. **A message names its files in its text**, one line for each: `[attached file ID: report.csv, 12345 bytes]`. The hub writes the line after it found the file. So the history, corrections, summaries, replay and the check of a repeated request know the files without a change. The line gives no right: an id opens a file only in its own conversation.
3. **The agent fetches a file when it needs it.** `get_file` copies it to `files/<id>/<name>` in the sandbox. The model gets the path, never the content, and reads a large file with its usual tools. `view_image` shows it an attached image of up to 2 MB. Without an id the tool lists the newest 100 files, also those of earlier turns.
4. **The agent hands over a file with `send_file`.** The hub keeps a copy, so a later change in the sandbox changes nothing for the person.
5. **Only the owner of the conversation** lists, downloads or removes. The check is the one of the conversation, and anybody else gets the answer of an unknown conversation.
6. **A download is an attachment** of the type `application/octet-stream`, with `nosniff` and a `sandbox` policy. Nobody looks at what a file claims to be, so no list of allowed types can be wrong.
7. **Limits.** 10 MB for a file, 10 files for a message, 1 GB for all files of a person. A name keeps its last part, without control and direction characters, and at most 200 bytes.
8. **Kept as long as the conversation.** Hiding a conversation keeps its files. The person can remove a single file for good, to get room again. The action log keeps that it happened, without the name.
9. **Without a sandbox an upload is refused** with `no_sandbox`: no agent could open the file.

## Alternatives
- **Object storage.** It fits large files, but every installation would run, secure and back up one more service, and a signed link would be a second way to a file beside our check.
- **Files on the disk of the agent only.** Nothing to store, but a team agent has no lasting disk, a download would start a sandbox, and the file could change after it was sent.
- **Attachments as a field of the message.** Cleaner for a reader of the API, but `sessions`, `history`, the engine protocol, replay and the summary would each have to carry it.
- **Put every attached file into the sandbox at the start of the turn.** One call less. But a turn that does not need the file would start a sandbox, and a failure there would end a turn that could do without it.
- **Give the text of a file to the model at once.** A table of 1 MB would fill the context, and a spreadsheet is no text.

## Consequences
- The database and its backups grow by the files. A backup of PostgreSQL holds all of them, at the same moment as the messages that name them. What an agent did not send is only on its disk.
- A copy goes through commands of the sandbox: 10 MB take about 170 of them on the way in and 70 on the way out, and each leaves an entry in the action log. A larger limit needs a way for files in the launcher.
- Files in conversations with a team count for a person who has left it, and only a new membership lets them delete those.
- No virus scan. A file from an agent is as trustworthy as its sources.
