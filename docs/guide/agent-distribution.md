# Install a reviewed personal agent from Git

This is a Hub operator command for one existing person, not a public API or a way to move their account. Use the [Hub command wrapper](operator.md#commands-and-settings) and the person's ID from `hub people`. The person must be active.

## Review and apply

Use an HTTPS repository URL from an approved Git host (GitHub, GitLab, or a host configured in `KUMONREN_SKILL_GIT_HOSTS`), without credentials, query or fragment. For distributions, the host must serve a Git-produced `.tar.gz` archive. ZIP is not supported.

Review the manifest **and all its files** in a clean, detached checkout of the exact commit. From a copy of Kumonren, compute the reviewed inventory locally; the helper reads the pinned Git blobs and makes no network requests:

```sh
FULL_COMMIT=$(git -C "$REVIEWED_CHECKOUT" rev-parse HEAD)
REVIEWED=$(python3 scripts/agent_distribution_digest.py "$REVIEWED_CHECKOUT")
hub agent-distribution preview "$PERSON_ID" "$REPOSITORY" "$FULL_COMMIT" --reviewed "$REVIEWED"
hub agent-distribution apply "$PERSON_ID" "$REPOSITORY" "$FULL_COMMIT" --approve "$APPROVAL"
```

Use the full lowercase commit hash (40 or 64 hex characters). A branch, tag name or short hash is not an approval. Preview validates the fetched files against the independently computed inventory without writing. It shows the current and proposed revision and which entries would change, including which schedules would pause or servers would be staged off. It does not print instructions, prompts or endpoints. Set `APPROVAL` to the value printed by that preview. If the inventory differs, investigate the mismatch rather than approving the forge's copy.

Apply without `--approve` refuses. Apply fetches the same pinned commit and checks the approval against the person, source URL, commit, reviewed contents and previous managed revision. If any of these changes, preview and review again. Retrying the last successful approval changes nothing, even if the person has since resumed a schedule or enabled a server. An older approval cannot overwrite a later update. The command never checks out code, follows links, runs repository code or connects to listed MCP servers.

## What is installed

- **Instructions:** a version of the person's normal [instructions](person.md#your-instructions). The first install will not replace existing personal instructions. An update that would replace a locally edited version is refused.
- **Skills:** a changed skill is imported as a personal **draft**. It is not in use until it goes through the ordinary [skill review, publish and use steps](person.md#skills). A previously published version remains in use. An untouched draft replaced by a new import remains in history. A local skill with the same name is not adopted.
- **Schedules:** prompt-only cron in the declared time zone, with no external delivery. New and changed schedules are paused. Resume explicitly as the person under [Schedules](person.md#schedules-and-events). Updating preserves run history; it does not reschedule pending work from the old definition.
- **MCP:** definitions are staged **off** only in `personal/PERSON_ID`, with the declared tools set to ask. Server names must be available in the installation-wide catalog. Apply never enables a server, tests connectivity, or attaches keys. Existing credentials stay in place; an endpoint change is refused while the server has any stored credentials.

After reviewing a server's endpoint and tools and applying that preview, copy `definition sha256:` from that server's line in the **same preview**, not the inventory digest or the approval token:

```sh
hub server on "$PERSON_ID" "personal/$PERSON_ID" "$NAME" --reviewed "$DEFINITION_SHA"
```

This uses the ordinary [MCP authorization path](operator.md#tools-of-mcp-servers). If the definition has changed, the enable is refused: review the new definition before trying again. `hub server off "$PERSON_ID" "personal/$PERSON_ID" "$NAME"` needs no digest.

One distribution owns only its entries for that person. A subsequent commit must use the same distribution name and repository URL. Unrelated personal content is not adopted or replaced. Removals and renames of managed entries are not supported in v1: the entire update refuses, with nothing written. A managed schedule that the person or their agent removed stays removed: preview lists it as `skip`, and later revisions update everything else without creating it again, even if its definition changed. If a proposed removal is urgent, pause the old schedule or turn off the old server explicitly; do not infer that a rejected update disabled anything. Person erasure also removes the distribution's managed state.

## Manifest v1

Copy the [example manifest](../../examples/agent-distribution/kumonren-agent.json) and the two companion files shown below to the root of a dedicated repository. The root `kumonren-agent.json` must be a UTF-8 JSON object with exactly these keys:

| Key | Value |
|---|---|
| `version` | Integer `1`. |
| `name` | Stable distribution name: lower-case letters, digits and hyphens, starting with a letter, at most 48 characters. |
| `instructions` | Boolean. If `true`, include a nonempty `instructions.md`; otherwise omit that file. |
| `skills` | Array of unique names (same spelling rules as `name`), each with one `skills/NAME/SKILL.md`. Use standard skill name and description frontmatter. |
| `schedules` | Array of objects with `name`, `prompt`, `cron` (five fields), and `timezone` (an IANA name or `UTC`). |
| `mcp` | Array of objects with `name`, `description`, `url` (HTTPS endpoint without credentials, query or fragment), and `tools`. Each tool has only `name` and `description` and takes no input fields in v1. |

Use empty arrays for sections you do not need. At least one entry is required. Do not include extra files, symlinks, executable files, unknown fields, duplicate names or duplicate keys, secrets (even in prose), role or provider settings, hooks, shell scripts, event triggers or enable flags. The format is native to Kumonren, not a Hermes profile format.

`instructions.md`:

```markdown
Summarize notes concisely. Separate decisions from open questions.
```

`skills/daily-notes/SKILL.md`:

```markdown
---
name: daily-notes
description: Extract decisions and open questions from a daily note.
---

Read the note, list its explicit decisions, then list any open questions.
```
