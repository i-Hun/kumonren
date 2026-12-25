# ADR-0064: A new conversation does not wait for the busy disk

Status: proposed 2026-12-24, together with its code. The owner asked for the function; this page says how it works. Builds on [ADR-0041](0041-launcher-and-volumes.md).

## Context
A person has one disk, and it runs one turn at a time. While one conversation computes for an hour, a question about a letter in another one waits for that hour. Turns of a team agent already have sandboxes of one turn, with their creation, key and removal.

## Decision
1. **Beside the disk.** When an engine asks for work and another turn holds the disk of the person, a new turn gets a sandbox of its own, named after it. It is the one of ADR-0041 for team agents: empty at the start, removed after the turn. The person sets up nothing.
2. **A conversation with files on the disk waits.** One that has run a command there may ask about its files, so its next turn goes to the disk only. So does a turn that began there and waited for its person.
3. **Ten at once.** One turn of a person works on the disk and nine beside it. Further ones wait. A turn that waits for its person does not count. `KUMOREN_TURNS_PER_PERSON` (Helm `hub.turnsPerPerson`, 1–100) changes the number. It was three at first; the owner wants a person to lead ten conversations.
4. **Sixteen in an installation.** One engine works on 16 turns by default (`KUMOREN_ENGINE_CONCURRENCY`), so one person with ten leaves six for the others. It was two: ten would never have run.
5. **The agent says it.** The hub tells the engine whose files the sandbox holds. Beside the disk the agent begins its answer with one sentence: it does not see the files of the person. It has no task board: the board is one for the person, and it would take up the work of the other conversation.
6. **Nothing else is new.** Rights, tools, approvals and the spending limits of the person are checked in every turn, wherever it works.

## Alternatives
- **Two turns on one disk.** They would overwrite each other's files, and Stop ends a sandbox with everything in it.
- **A copy of the disk.** The copy costs time and space, and its changes would have to be merged back.
- **Take a sandbox with the first command.** A turn without commands would never wait. But its prompt and tools are written before it, and a turn that needs the disk later would stop in the middle.
- **No limit for a person.** One script that opens conversations would take every engine from the others.

## Consequences
- Files made beside the disk are lost after the turn. The agent has to give its results in the answer or [send them as files](0058-files-of-a-conversation.md).
- The next turn of such a conversation may get the disk, if it is free, and does not find the files of the turn before.
- Two people with ten long turns each fill an installation. A larger one needs more engines or workers.
- **What a server needs.** A turn mostly waits for the model. With 16 turns at work on Docker Compose (2026-12-25, a stand-in model, four commands in each turn) the hub took 115 MB, the engine 95 MB, PostgreSQL 110 MB and the launcher with OpenShell 240 MB; no request failed for want of one of the hub's ten database connections. An engine whose 16 turns each read twelve results of 200 KB peaked at 155 MB.
- The sandboxes decide. One exists from its first command to the end of the turn. On Docker it takes what its commands take, at most 1 GB, and about 60 MB idle. Kubernetes reserves the whole 1 GiB and a volume of 2 GiB for each: 16 GiB for 16 turns. A cluster with less sets lower numbers, or a sandbox does not start and the agent is told so.
- Upgrade the hub before the engines. An old engine calls the sandbox one of a single turn, but does not say why.
