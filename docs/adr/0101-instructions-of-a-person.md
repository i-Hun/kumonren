# ADR-0101: A person tells their agent once how to work

Status: proposed 2026-12-26, together with its code. The owner asked for the function; this page says how it works. Builds on [ADR-0059](0059-agent-is-one-text-file.md), [ADR-0065](0065-keys-for-programs.md) and [ADR-0103](0103-deletion-and-retention.md).

## Context
People repeat in each conversation which language and tone they want and how they like to work. Memory is something else: the agent searches it when it needs a fact, and it works only where a search engine is set up.

## Decision
1. **One text for each person**, up to 4000 characters, in `instructions.version`. The person reads and changes it on `/app/instructions` and at `/api/v1/instructions`. A program with a key cannot, and no tool of an agent writes it.
2. **Every change is a new version**, and no version is changed. An empty text takes the instructions away. A change names the version that was read, so that a change made meanwhile elsewhere is not lost.
3. **A turn works with the version in use when it was opened.** The first claim writes its number into the journal of the turn (`instructions.version`), and a later claim goes on with it. A turn of a person who never wrote any has no such event.
4. **Only the person's own agent gets it.** Not the agent of a team, not an agent that people wrote, not an executor of a split task, and no conversation of a program, which could ask the agent to repeat it.
5. **It gives no right.** The hub hands the text to the engine and reads nothing from it. Tools, budgets, network and every question to a person stay as they are. The prompt says so to the model too.

## Alternatives
- **Memory records.** The model finds them only when it thinks of searching, and they need a search engine.
- **A personal skill that is always read.** It goes through draft, review and publishing for two sentences, and a written agent is something else than the person's own.
- **A field on the person, without versions.** Nobody could say later what a turn was told.
- **A version of the registry.** It adds a kind to every table and route of the Skill Hub.

## Consequences
- All engines have to be new before someone writes instructions: an old one does not know them, while the journal names a version.
- Old versions stay, also what a person regrets writing. Erasing the content of the person deletes them all; no age does.
- A person who wants their language from a written agent too has to say so to it.
