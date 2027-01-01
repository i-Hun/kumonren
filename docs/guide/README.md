# Guide

These guides describe the code in this checkout. Published releases may behave differently.

- [Install](install.md): on one computer or in Kubernetes. CI runs its commands.
- [Object storage](object-storage.md): configure an S3 bucket or directory, move objects and choose a restore destination.
- [Set up a team](team-setup.md): guide company sign-in, model, spending and installation from the terminal.
- [Run it](operator.md): sign-in, people, models, tools, limits, backup, upgrade and troubleshooting.
- [Sign-in in the web](sign-in-settings.md): add more sign-in providers and set up the company directory without a restart.
- [Several replicas](replicas.md): upgrades without downtime, the loss of a node, PostgreSQL failover and load.
- [Emergency account](emergency.md): get in when company sign-in does not work.
- [Secrets in Vault or OpenBao](secrets.md): keep the keys of the installation in your secret store.
- [Model providers](model-providers.md): add them in the web, with a key or a role of a cloud account.
- [Your ChatGPT plan](chatgpt-plan.md): use it instead of an API key, on your own computer.
- [Files a command can touch](sandbox-files.md): how the sandboxes of Docker and Kubernetes differ.
- [Hosts of sandboxes](sandbox-hosts.md): ports, wildcards, private hosts and a preview of them.
- [Keyed requests](keyed-requests.md): let a command call an API with a token that the sandbox never holds.
- [Speech, images and video](media-models.md): send them through the model gateway.
- [Web search](web-search.md): without a key, on in a new Compose installation, or with your own SearXNG.
- [Browser](browser.md): test forms and take screenshots in the standard sandbox.
- [Documents](documents.md): text of PDF, Word, Excel and PowerPoint files in the standard sandbox.
- [Commands on a host over SSH](ssh-sandbox.md): keep the sandboxes on one machine of your own.
- [Move from another platform](import.md): people, conversations, tasks and skills from a file, or an export of Hermes.
- [Install a personal agent from Git](agent-distribution.md): review a pinned commit, then install or update its managed entries for one person.
- [The action log](action-log.md): what it holds, which reads and which connections it records.
- [Use it](person.md): chat, approvals, files, skills, memory and boards.
- [Ask an advisor](advisor.md): opt in to a second opinion during a personal chat turn.
- [Who checks the result](result-check.md): choose how your agent's card is checked.
- [Limit the agents of a team or a card](agent-limits.md): what waits for a person, whatever the agent may decide.
- [Plugins](plugins.md): add tools, local MCP servers and hooks to your sandbox.
- [Skill curator](skill-curator.md): skills that the agent writes and keeps small.
- [Team wiki sources](wiki-sources.md): connect a tracker, documents or a repository, and check authored pages.
- [Tool approvals](approvals.md): what a yes permits for a send, MCP call, list, plan or executor.
- [Local projects](local-project.md): snapshot, rollback, send files and page requests, and opt into send hooks.
- [Checkpoints](checkpoints.md): see what the agent changed in your files, and restore them.
- [Sandbox state](sandbox-state.md): why a sandbox stopped or broke.
- [Commands on your machine](machines.md): install the connector, choose the machine of a conversation, set what may run without a question, and revoke it.
- [Release](release.md): publish a version, and rehearse it without publishing.
