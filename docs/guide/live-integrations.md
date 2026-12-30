# Operator-assisted real integrations

This opt-in scenario records 13 **human observations** for [#10](https://github.com/i-Hun/kumonren/issues/10). It is not CI, a deployment tool, or a provider probe. The Python 3.11+ standard-library runner uses only local Git and terminal input. It does not contact the Hub or providers, look up credentials, or perform any of the product actions. Use the scoped apps in another window while the runner waits. Do not enable scheduling or use stand-ins.

## Pin the deployment and scope

Use a clean tracked checkout and a disposable, non-production environment. Privately obtain the trusted build record for both **Hub and engine** artifacts built from the same full lowercase 40-hex Git commit. Compare the actual running Hub and every engine instance's image IDs or digests (Compose container inspection or Kubernetes pod status) to that build record. A tag, the chart revision, or the checkout alone does not prove what is running. See the [install guide](./install.md) and [same-commit image configuration](../../deploy/dev.example.yaml). Repeat for every deployment used and verify that their build commit matches local `git --no-replace-objects rev-parse --verify HEAD`. The runner checks tracked files against the original commit, ignoring Git replacements. If you cannot establish the match, do not confirm scope.

Use only explicitly authorized dedicated test accounts, bots, tenants, rooms, projects and provider keys. No production accounts or data, corporate GitLab hosts, or releases. Agree on cost and quota limits [before testing](./operator.md#limits-and-spend). Keep credentials in the apps or approved secret storage, never in this terminal or in the report. Run only the actions you have permission to take.

## Prepare the dedicated integrations

| Integration | Setup |
|---|---|
| Mattermost | Create a dedicated bot on a test instance and invite it to a private channel. Configure its URL and bot token using [chat settings](./operator.md#chat-memory-and-programs). |
| Slack | Install a dedicated Socket Mode app in a test workspace, with app and bot tokens and access to DMs, mentions and the invited private test channel. See [team setup](./team-setup.md#non-interactive-use) and [chat settings](./operator.md#chat-memory-and-programs). |
| Telegram | Create a dedicated bot, add it to a private test group, and follow the [privacy and re-add instructions](./operator.md#chat-memory-and-programs). For a forum group, configure and use a private test topic. |
| OIDC | Register a dedicated confidential client and exact callback with the test issuer. Follow [Sign-in](./operator.md#sign-in), including admission for the test user. Use the dedicated issuer’s OIDC sign-in, not the local access token. |
| SCIM | In a dedicated IdP tenant (for example, Entra), use the same test identities as for OIDC and enable provisioning to the Hub's `/scim/v2` with a dedicated token. Use the `KUMONREN_SCIM_*` settings in [chart values](../../deploy/helm/kumonren/values.yaml) or [Compose](../../deploy/compose/compose.yaml). Map SCIM `externalId` to the stable identifier in the configured OIDC claim (`sub` by default); use a dedicated non-admin user for deprovisioning. With `KUMONREN_SCIM_ALLOWED_GROUPS` only members of the named groups may work here; a person whom the directory knows is checked when the directory next changes them or their groups. |
| Model key failover | Use a real provider and a dedicated two-key pool for the same model, following [Models](./operator.md#models) and the [gateway example](../../deploy/compose/models/model-list.example.yaml). Within the approved cap, arrange a real recoverable rejection (such as a rate limit or exhausted quota) of the first key. Enable private gateway evidence that distinguishes the keys and correlates events to the same Kumonren request. For that request, verify either an attempt with the first key that the provider rejects, or an explicit gateway cooldown or exclusion decision that skips the first key because of its real provider rejection. Then verify routing and success through the second key for that same request and model. Rotation or an unrelated earlier rejection is not enough. If the events cannot be correlated, do not mark `PASS`. Keep raw gateway data private. |
| GitLab MCP | Set up a dedicated GitLab account and disposable non-production project with a known synthetic fixture. Publish and enable the scoped [MCP server](./operator.md#tools-of-mcp-servers), connect through [Your accounts](./person.md#your-accounts), and require a human [approval](./approvals.md) for the chosen write. |
| Voice, image and video | Configure real transcription, speech, image and video providers with the dedicated keys, models and prices in [Models](./operator.md#models) and [chart values](../../deploy/helm/kumonren/values.yaml). Use a real microphone in [Chat](./person.md#chat) and an agent with the generation tools. The scenario neither stores nor publishes audio recordings or generated media. |

A Hub supports one chat bot at a time. Use separate verified deployments or reconfigure the dedicated deployment between providers. For each, [link the test user](./person.md#elsewhere) and explicitly allow the private room in `/app/mattermost`. Seed an existing synthetic thread and a neighboring thread before the shared check.

## Run locally

From the repository root, offline preflight needs no credentials or TTY:

```sh
python3 test/scenarios/live_integrations/run.py --preflight
```

Expect exit **1**, authorization `unverified`, and all rows `NOT_RUN`. Preflight runs no product checks. After verifying the deployment as above, set `SHA` to that full build commit, then run in an interactive terminal:

```sh
python3 test/scenarios/live_integrations/run.py --live --sha "$SHA"
```

Standard input and standard error must be terminals; redirect only stdout if saving the JSON. Use an ordinary full Git checkout: index flags that hide tracked changes, submodules, and executable Git clean filters are refused. Type `confirm` and Enter only if the revision and scope statement is true for all deployments; otherwise type `decline` and Enter. Read each observation instruction before acting. Type one lowercase choice and Enter:

| Key | Status | Meaning |
|---|---|---|
| `p` | `PASS` | You observed **every** required product behavior for this case. Provider authentication alone is insufficient. |
| `f` | `FAIL` | You ran the authorized check and observed a required outcome fail. |
| `b` | `BLOCKED_PERMISSION` | Required permission, access or consent is missing. Do not bypass it. |
| `n` | `NOT_RUN` | The case was not run or completed; no outcome is claimed. |

The JSON records UTC time, exact local commit (`null` if unavailable), evidence mode, scope confirmation, a fixed run reason, and each case/status. `operator-observed` is not automated verification. EOF or interruption leaves all unanswered rows `NOT_RUN`. Exit **0** requires an operator-confirmed `PASS` on every case; all other reports exit **1**. Invalid command syntax exits **2** without a report.

```sh
python3 -B -m unittest discover -s test/scenarios/live_integrations -p test_run.py -v
```

These offline tests validate the runner only. Synthetic choices in the tests are not integration evidence.

## Troubleshoot privately; update #10 manually

Inspect [Hub and engine diagnostics](./operator.md#troubleshooting), provider delivery/provisioning details, and gateway routing metadata privately. Keep raw logs, transcripts, screenshots, recordings, generated media, credentials, URLs, IDs, filenames and markers out of the public report. Clean up disposable provider state and revoke temporary access when done.

Edit the body of [#10](https://github.com/i-Hun/kumonren/issues/10) with the pinned SHA, UTC time, evidence mode, authorization, and all case statuses. Include only sanitized reasons, such as “approval unavailable” or “reply appeared outside the expected thread,” without copying raw material. Do not combine evidence from different revisions or present preflight as a live result. Nothing is posted automatically. Only observed product failures warrant separate actionable issues; permissions are blockers, not defects.

Cross-reference the same sanitized evidence in [#55](https://github.com/i-Hun/kumonren/issues/55) for shared-thread feature checks (new interactions and attachments do not gate this matrix), [#56](https://github.com/i-Hun/kumonren/issues/56) for GitLab and related real web verification (no web row here), and [#62](https://github.com/i-Hun/kumonren/issues/62) for voice-provider evidence, not wake-word behavior.
