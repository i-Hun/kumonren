# The action log

Administrators and auditors read it in the web interface; `hub audit` of [Run it](operator.md) prints it. It holds who did what to which thing, and whether it was allowed, never the text of a message, a file or an answer.

## Reads of private data

A read through the API of conversations and their files, boards, memory, instructions, wiki pages or waiting approvals leaves a `data.read` entry with the person and the address that was read, such as `board`. A conversation is named by its id and never by its name; with one local person the name is the id, so the entry says `sessions` alone. A page asks again every few seconds, so one entry stands for a person, an address and an hour. Searches of conversations and memory are recorded the same way, without what was searched for. A read that cannot be recorded is not answered.

## Connections of sandboxes

A connection to a host that a sandbox was refused leaves a `sandbox.network` entry with the sandbox and the host. One that was let through leaves a `sandbox.connect` entry, once an hour for one sandbox and host: it says that the host was reached, not how often. A host that is no plain name is written as its digest. The `ssh` driver has no proxy and records neither.

The entries of both kinds are kept and exported like the others.
