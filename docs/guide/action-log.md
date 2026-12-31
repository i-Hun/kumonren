# The action log

Administrators and auditors read it in the web interface; `hub audit` of [Run it](operator.md) prints it. It holds who did what to which thing, and whether it was allowed, never the text of a message, a file or an answer.

## Reads of private data

A read through the API of conversations and their files, boards, memory, instructions, wiki pages or waiting approvals leaves a `data.read` entry with the person and the address that was read, such as `board`. A conversation is named by its id and never by its name; with one local person the name is the id, so the entry says `sessions` alone. A page asks again every few seconds, so one entry stands for a person, an address and an hour. Searches of conversations and memory are recorded the same way, without what was searched for. A read that cannot be recorded is not answered.

The entries are kept and exported like the others.
