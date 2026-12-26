# ADR-0103: Content is deleted on request, and by age if the installation says so

Status: proposed 2026-12-25, together with its code. For [#308](https://github.com/i-Hun/kumonren/issues/308). Uses [ADR-0029](0029-backup-and-restore-topology.md), [ADR-0057](0057-list-and-removal-of-conversations.md), [ADR-0066](0066-scheduled-maintenance.md) and [ADR-0071](0071-large-bytes-in-s3.md).

## Context
A company has to answer a deletion request and should not keep texts for ever. ADR-0057 only hides a conversation.

## Decision
1. **Two requests.** A person deletes the content of a conversation of theirs (`DELETE .../sessions/{name}/content`). An administrator deletes that of a person (`DELETE /api/v1/people/{id}/content`, or the command `erase ID`). Running turns are asked to stop, and until they have, the answer is `turns_running`. Each conversation goes whole in one transaction with its entry in the action log. A repeat finishes what is left.
2. **With a conversation go** its messages, answers, private drafts, summaries and title; the journal; the saved answers of models; cards and what they sent; questions; kept results of MCP calls; images and files; what the agent remembered in it, with the copies in teams; what checks kept of it; the parts that it split off; what triggers sent into it; the texts that a chat delivered.
3. **With a person go** all their conversations, those with team agents too; all their memory records and their copies in teams; their triggers, their own board, their own skills and what they proposed from them; their keys for MCP servers; their WhatsApp number; their disk, which a running hub removes.
4. **What stays:**
   - Money: the records of `usage`, with ids, models, tokens and cost. Bills and limits need them.
   - The action log and the journal of turns in `audit`: ids, codes and digests, no text.
   - The account and the entry of the company directory.
   - The name that a client gave a conversation, and the name of a program key.
   - What belongs to a team: cards on its board, skills shared with it, its agents.
5. **A disk belongs to a person.** Deleting one conversation leaves the files that its commands wrote there.
6. **Indexes and the bucket follow.** A deleted memory record leaves the search index like any other. A deleted file or image leaves the bucket within a day and an hour.
7. **Retention is two settings** in days. `KUMONREN_KEEP_CONVERSATIONS_DAYS` deletes a conversation that had no message, answer or upload for so long. `KUMONREN_KEEP_MEMORY_DAYS` deletes a memory record that nobody changed for so long. Without a setting everything is kept. An hourly task takes a part of what is due at a time.
8. **Backups keep what they hold** until they expire: database, WAL, objects and disks. A restore must not bring it back. The hub lists each erasure, `rights-now` writes the list into the rights file, and `restored` does again what the restored database lacks, before any hub starts. So `rights-now` runs after an erasure too, and a restore without that file brings the content back.

## Outside the hub
The chat server, a receiver of traces with texts, a receiver of the action log, the model provider and logs keep what they got. Their retention is the operator's duty.

## Alternatives
- **One database function over all schemas.** A module owns its tables.
- **A queue that deletes later.** The caller could not tell when it is done.
- **Blank the texts and keep the rows.** Every check on a text would need an exception.
- **Delete money and audit too.** No bill and no decision could be checked.
- **Encrypt for each person and drop the key.** Every read and every index would need the keys.

## Consequences
- Journals, saved answers, cards and versions of skills could never be deleted before. Now they still cannot be changed, but erasure deletes them.
- A person who is not shut out can begin new work meanwhile, and the removal of their disk may take files of it.
- Legal hold is not there: nothing keeps a conversation from being deleted.
