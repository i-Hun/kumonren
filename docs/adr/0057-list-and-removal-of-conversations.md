# ADR-0057: A removed conversation is only hidden from the list

Status: accepted 2026-12-24. Uses [ADR-0054](0054-rights-of-a-person.md).

## Context
People need a list of their conversations, titles and a way to clear it. `sessions` holds the messages, `rights` holds whose a conversation is, and no module reads the tables of another.

## Decision
1. **Removal hides, nothing more.** Text, answers, files, cost and audit stay, a running turn goes on, and the conversation still opens by its name. A new message lists it again. Erasing data is a separate decision.
2. **The list is the person's own.** People of a company see the conversations that `rights` gives them, those with a team while they are a member. The local user also sees every session without an owner.
3. **`sessions` owns title and removal.** Both change with the session row, so a message and a removal at one moment have an order. Without a title the first line of the first message is shown. A message of files alone is shown by the name of the first file.
4. **The hub joins by ids.** It asks `rights` for the ids and `sessions` for one page of them. For the local user it asks for the owners again after the page, as a colleague may start one in between.
5. **The action log keeps each change** in the same transaction, without title or name.

## Alternatives
- **A separate table with a copy of owner and time.** One query for a page, one more place to keep right.
- **Delete the rows.** The audit and the charge journal name the session, and a mistake could not be undone.

## Consequences
- Every page reads the ids of all conversations of the person, for the local user those of everybody. Revisit at thousands per person.
- A person who wants their text gone cannot do it here.
