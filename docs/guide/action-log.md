# The action log

Administrators and auditors read it in the web interface; `hub audit` of [Run it](operator.md) prints it. It holds who did what to which thing, and whether it was allowed, never the text of a message, a file or an answer.

## Reads of private data

A read through the API of conversations and their files, boards, memory, instructions, wiki pages and their sources, schedules and their runs, the files, proposals and curator reports of skills, waiting approvals, the switches of the wiki with its last pages, the facts of a personal wiki that can be shared, notices of turns, stored sign-ins of websites, or the spend by conversation leaves a `data.read` entry with the person and the address that was read, such as `board`. Searches of conversations and memory are recorded the same way, without what was searched for. A read that cannot be recorded is not answered. The tools `read` and `wait` at `/mcp` are such reads of a conversation too.

Lists of configuration are not recorded: which skills, agents, models, servers, keys and settings there are, with their names and descriptions. The files and the history of a single skill are.

- A conversation is named by its id and never by its name. The name is the id for the local person, so there the entry has its digest.
- The facts name the `team` whose data was read, or another `scope`, so the log of a team holds these reads. A list of what a person has everywhere, such as their waiting approvals, names no team.
- The events of a turn leave `turn.read` with the turn, one for a person, a turn and an hour, and the log of a team finds it by the conversation of the turn. A refusal leaves one each time.
- A program with a key reads as the owner of the key, and the fact `key_id` names the key. A lead who opens a conversation of a key of the team is the one who read it, on behalf of the key.
- An address that is too long for an entry ends with its digest.
- A page asks again every few seconds, so one entry stands for a person, an address, its facts and an hour.
- Opening a conversation leaves `conversation.access`. Who only reads it has one for a person, a conversation and an hour. A message, a stop, another change and a refusal leave one each time.
- `POST /v1/chat/completions` gives whoever asks the answer to their own message, so it leaves `conversation.access` as a message does, and no `data.read`.

## Refusals without a login

A request without a good token, key, session or form key leaves `token.refused`, `key.refused`, `form.refused` or `sign_in` by `anonymous`. Anybody can send such requests without end, so one entry stands for a name, a target such as `api`, an hour and one start of a hub: it says that somebody was refused, not how often. Requests that arrive at the same moment can each leave an entry.

Some refusals of a caller with a working token or key leave an entry each time: `autonomy.refused`; `key.refused` for what no key may do, or when the owner of a working key may not start a conversation; and `token.refused` for the token of one turn used on another, or for a bad or expired turn token that the sandbox launcher sends.

## Requests with a key and steps in the browser

A [request with a key](keyed-requests.md) leaves `sandbox.keyed_get` with the kind of action: read, change or removal. When the hub prepares a question for approval, it records `sandbox.keyed_wait` instead. `Done` means the question is ready, not that the request was sent. Sending it after approval leaves a separate `sandbox.keyed_get`. The log names the host only for a request that passed the destination checks, never for a refused destination.

A click or typing leaves `browser.click` or `browser.type` with the host of the HTTP or HTTPS page the browser ended on, if known. Neither the browser entries nor the keyed requests include the URL path, query, request body or typed text.

## Connections of sandboxes

A connection to a host that a sandbox was refused leaves a `sandbox.network` entry with the sandbox and the host. One that was let through leaves a `sandbox.connect` entry. Either is written once an hour for one sandbox and host: it says that the host was refused or reached, not how often. The hour is counted by each process of the launcher alone, so after a restart or with several of them there can be more entries. A launcher that has too many at once says in its own log which sandbox misses some. A host that is no plain name is written as its digest. The `ssh` driver has no proxy and records neither.

The entries of both kinds are kept and exported like the others.
