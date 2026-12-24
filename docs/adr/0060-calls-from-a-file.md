# ADR-0060: Calls of tools come from a file, and one yes covers the list

Status: proposed 2026-12-24. Extends [ADR-0006](0006-mcp-hub.md) and [ADR-0051](0051-held-call-continues-once.md). Needed by [#247](https://github.com/i-Hun/kumoren/issues/247).

## Context
An agent works in a company's systems through their MCP servers and does not know which product is behind one. Two things did not fit into one call at a time:

- **Many calls.** Reading a project of 300 files, or labelling 200 cards, took one reply of the model for each.
- **Long arguments.** To commit files that it changed in the sandbox, the model had to write all of them again, letter by letter.

Both waste money, and the second makes mistakes. A person would answer 200 questions about 200 cards.

## Decision
1. **The tool `call_tools` takes two paths:** a file with calls, one JSON object on a line, and a file for the answers. A script in the sandbox writes the first and reads the second. The agent of a turn without a sandbox does not get it.
2. **The engine carries, the hub decides.** The engine reads the file and makes every call as a `call_tool` of its own, eight at once, or one by one until an error if the model asks for the order. The sandbox gets no network, no token and no address of the hub.
3. **One question.** The hub reads the list first. It shows the person every call that needs a yes, whole and with its number, and asks once. The yes is bound to the digest of this text, as for one call. Which calls need a yes is written down when the list first comes, so a later change of the catalog neither overrules a no nor asks twice.
4. **The yes for the list becomes a yes for each of its calls,** in the transaction that uses it up: of the same person, for the same tool and arguments, until the same deadline. From there on nothing is special: rights, budget, key, the question of the gateway and the send record are checked for each call, and each goes out at most once.
5. **A list may always be run again.** The id of a call is the id of the list and the number. After a crash the hub gives what it recorded and sends nothing twice.
6. **What a file gets is not cut for a model:** up to 256 KB of an answer instead of 20 KB, only the fields of the `output_schema`. The line says whether it is an answer or an error, and a longer answer is an error.
7. Limits: 1000 calls and 1 MB in a file, 20 MB of answers. The file with the calls may not be in `/tmp`, which a stopped sandbox loses while the person decides.
8. **A server describes itself.** `server read` asks a server for its tools and prints the text that `server publish` takes, so nobody writes it by hand. The operator reads it first. A tool asks a person unless the server says that it only reads. Only this request goes past the gateway, and it calls no tool.

## Alternatives
- **Git through the hub.** Whole projects at once, with history and binary files. But it is a second way to a system, with keys, addresses and approvals of its own, and works for code alone. To decide again if projects are too large.
- **The sandbox calls the hub.** A script could use an answer at once. Each would hold a token and a route to the hub, and today it has no network of ours at all.
- **The hub runs the list.** Fewer requests, but Stop, a lease and a lost reply would need a second set of rules there.
- **A yes for the tool instead of the calls.** One question, but the person would not see what is sent.

## Consequences
- A call cannot use the answer of another one in the same file. The agent makes a second file.
- Calls that need nobody are not shown. An error in one call does not stop the others.
- A tool that begins to ask after the yes asks for its calls one by one.
- The answers of the calls are kept in the database, so reading a project leaves its text there.
- Text files only: an MCP tool gives a program text.
- A long list is long to read. It is shown as text, and Mattermost sends the person to the web when it does not fit.
