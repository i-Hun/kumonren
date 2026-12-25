# ADR-0062: The agent asks a question with a default and a deadline

Status: accepted by the owner 2026-12-25. Uses the wait of [ADR-0051](0051-held-call-continues-once.md).

## Context
"Make the report" may mean November or December. The agent could only guess, or end its turn with a question in plain text and lose the thread of the work. Other platforms show a choice, but then the agent stands still until somebody comes back.

A turn can already wait for a person: a call that needs a yes is held, the engine lets the turn go, and an answer or the deadline makes it claimable again.

## Decision
1. **One tool, `ask`.** It takes a question, two to five options, the default among them and how long to wait, from a minute to a day. The person picks an option or writes their own words.
2. **Without an answer the turn goes on.** After the deadline the same call returns the default. The journal of the turn gets `question.lapsed`. When such a turn completes, the hub itself puts one line for each lapsed question before the stored answer (the field `note` of a structured answer), so the web page, the API and Mattermost all show it. The model is told not to repeat it.
3. **An answer is text and never a permission.** Questions have a package and a table of their own. They share no row, id or route with [approvals](0034-approval-card-and-scopes.md), so an answer such as "yes, send it" allows no call.
4. **The wait is the one of a held call.** One question for a call: its id is a digest of the turn and the call, a repeat finds it and never moves the deadline. The first answer is stored in one transaction with the end of the wait. The clock of the database decides whether it came in time, and what the turn heard stays so.
5. **The web and Mattermost answer the same row.** A waiting turn shows `question` in the API. In Mattermost the number or the text of an option is the answer, and so is `answer` with own words. `link` and a word stays a command. Any other post, and one that comes too late, is a message as before.
6. **The text is shown as text.** A question with invisible or direction-changing characters is refused, as for an approval.

## Alternatives
- **A kind of approval.** One table less. Then one wrong check would turn an answer into a yes for an action.
- **End the turn with the question.** No new code. The answer opens a new turn, a forgotten question stops the work for good, and there is nothing to press.
- **Wait without a limit.** A forgotten question blocks its conversation.
- **A deadline from the settings.** The agent knows better whether the default is harmless in five minutes or in a day. The hub only sets the bounds.
- **A code in Mattermost, as for `approve`.** An approval needs it, because a wrong yes acts. A conversation has one open question at a time.

## Consequences
- Later messages of the conversation wait behind an open question, as behind an approval. Stop ends it.
- The note does not depend on the model. It is part of the stored answer, so the next turn reads it too; a replay takes it off before it compares.
- Several questions are asked one after another.
- When the engine never hears that its question was stored, the turn goes on, and the question stays open until its deadline. A later wait of the same turn may then last until that deadline, an answer or Stop.
- When a hub dies between storing an answer from Mattermost and marking the post, the post is read again. It repeats the answer while the turn runs, and later it is a message.
