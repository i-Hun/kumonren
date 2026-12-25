# ADR-0053: A skill is `SKILL.md` with text files, stored as one text

Status: accepted by the owner 2026-12-23. Fills in [ADR-0016](0016-registry-in-hub-postgres.md) for skills. Needed by [#63](https://github.com/i-Hun/kumonren/issues/63).

## Context
A skill is instructions for a model, often with reference tables and templates beside them. The registry stores a version as one text of up to a megabyte with one digest. How several files become a version was open, and with it what the check before publishing has to read.

## Decision
1. **A skill is a `SKILL.md` and other text files**, together up to one megabyte. The fields at the top of `SKILL.md` follow the [Agent Skills format](https://agentskills.io/specification).
2. **All files are one JSON text** in the body of the version. One digest covers them, and a version is saved whole or not at all.
3. **Formats are a list of what is allowed:** Markdown, plain text, CSV, TSV, JSON, YAML, TOML, XML. Pictures, scripts and programs do not pass.
4. **A skill gives no right.** A field that means nothing here, such as `allowed-tools`, stops the check instead of being ignored, so nobody believes that it works.
5. **A person sees all that the model reads.** Characters that are invisible or change the order of a line do not pass.
6. **Review is the quarantine.** The check runs before review and again before publishing. The digest of a text that passed is kept, and only a text with such a digest is given out, also when somebody publishes past the check.

## Alternatives
- **Only `SKILL.md`.** Simplest. Tables and templates would have to be pasted into the instructions, and the model would read all of them every time.
- **An archive with any files.** Takes pictures. It needs a table for bytes, limits for unpacking and a check of every format, and the owner of a skill could not read what a proposed change does.
- **Git as the store.** History and review for free, but a second place of truth beside PostgreSQL, against ADR-0016.

## Consequences
- A version, and later a proposed change, can be compared file by file as text.
- A public skill with a script or `allowed-tools` has to be edited before it is taken.
- A new layout of the JSON needs a new format number and a reader for the old one, because a published version never changes.
- The check finds form, not intent. Plain words can still ask a model to do harm, so a person reads the text before it is published, and the rights of the turn stay the limit.
