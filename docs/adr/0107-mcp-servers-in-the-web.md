# ADR-0107: An administrator manages MCP servers in the web

Status: proposed 2026-12-26, together with its code. Needed by [#303](https://github.com/i-Hun/kumonren/issues/303). Builds on [ADR-0006](0006-mcp-hub.md) and [ADR-0063](0063-keys-of-persons.md).

## Context
A server is published from a text file with the command `server`, so only whoever has a shell connects one. A published server is for one scope: the company, one team or one person.

## Decision
- **Who:** an administrator of the company, in the web and in `/api/v1`. Anybody else gets 403 and the page shows nothing. A lead of a team does not get it: whoever adds a server chooses an address that the hub calls.
- **Which servers:** those of the company. The page reads what a server says about itself, the administrator chooses tools and marks, and the hub publishes the same text as the command.
- **Teams:** a server of the company is for everybody or for named teams. The list is kept beside the server, not in its text, so another version and the command leave it as it is. It is read with every list of tools and every call, so a person who leaves a team loses the server at once. The agent of a team gets what is for that team or for everybody.
- **Keys** go in and never come out: the API gives only the header.
- **Questions:** the marks say what a tool does. Whether an agent asks is still the level of the installation ([ADR-0079](0079-autonomy.md)), and the page says which it is.
- What a server hides from readers, such as direction-changing characters, is written out as numbers in the draft, and a text that holds them is refused.
- Every change is in the action log: a new version by the registry, the switch, the key, and who may use the server.

## Alternatives
- **One record for each team.** A name is unique in the installation, so two teams would need two names, two keys and two texts.
- **Share the registry record with teams, as skills are.** A second log of access for a short list that only an administrator writes.
- **A right for each tool and team.** Nobody asked for it; a written agent can already name single tools.

## Consequences
- Servers that the command published for a team or a person are not on the page, and cannot be limited there.
- A limit does not delete the keys that persons gave: they cannot be used until the person may use the server again.
- The hub asks any address that an administrator enters for its tools, as `server read` does.
