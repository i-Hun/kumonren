# ADR-0092: A skill from outside is imported as a draft

Status: proposed. Extends [ADR-0053](0053-skill-is-text-files.md). Needed by [#292](https://github.com/i-Hun/kumonren/issues/292).

## Context
Teams want to take a ready skill without copying files by hand. An outside package is untrusted: it may hold scripts, hooks and local MCP servers, its paths may leave its directory, and its address may point into the network of the installation.

## Decision
1. **An import only makes drafts.** Check, review and publishing stay as they are. Nothing of a package is run, written to disk or put in use. A name that has a draft is left out.
2. **A source is a commit of a repository on an allowed host, or an uploaded ZIP or tar.gz archive.** Allowed are `github.com`, `gitlab.com` and the hosts of `KUMONREN_SKILL_GIT_HOSTS`. The hub takes the archive of the commit over HTTPS; no Git runs. A branch or a tag is refused.
3. **The address is checked before the request**, as in [ADR-0050](0050-sandbox-egress.md): every address of the host must be public, the request goes to the checked address, TLS verifies the name, and no redirect is followed.
4. **Limits:** 10 MB packed, 30 MB unpacked, 2000 entries, 50 skills, and for each skill the limits of a skill. A path that leaves the package refuses all of it. Links are not followed.
5. **The report names every file that was left out and why.** A package in plugin form gives its skills; the remote MCP servers it names are listed without their headers and keys, for a person to connect by the usual steps.
6. **The origin is kept with each version:** address, commit, directory, digest of the archive and digest of the draft as imported. It never changes.

## Alternatives
- **Run Git.** Works with any host. It needs Git in the hub image, a process on outside data, and gives no bound on what is fetched or which address is asked.
- **Leave the fetching to the person** and take uploads only. Safest, but the commit that the text came from is then a claim.
- **Keep the whole package.** Scripts would be stored that no part of the product may run.

## Consequences
- A repository larger than the limits cannot be imported, even when the wanted skill is small; its directory can be uploaded.
- Another kind of host needs the form of its archive address in code.
- A private repository is not reachable: an import sends no key.
- A key written into the path of a server address is stored with it: nothing tells it from a name.
- A forge serves the commits of forks under the address of the repository, so a person who imports checks the commit, not only the address.
