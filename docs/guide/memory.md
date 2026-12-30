# Memory search

PostgreSQL holds the records and decides who can see them. With no engine or Hindsight address and key configured, the hub searches by word in PostgreSQL. Setting just the Hindsight address and key still selects legacy `hindsight`, as does naming it explicitly. The [Compose memory overlay](../../deploy/compose/memory.yaml) defaults to that mode. The `postgres` semantic engine keeps its index in the hub database; see the model server settings in [Helm values](../../deploy/helm/kumonren/values.yaml).

## Named personal agents

A [named personal agent](person.md#agents) with `remember` and `recall` keeps its own records across conversations and new published versions. Memory follows `person/<owner>/<name>`, not the conversation or the version. Named agents always use PostgreSQL word search, with recent records as a fallback. Their queries and records never go to a semantic engine. Other agents cannot recall those records, and named conversations do not feed the default personal wiki.

The owner can see, correct, delete, and export named records in **Memory**. The list and export identify the agent; ordinary memory search and sharing to teams exclude these records.

Named chats stay visible in your conversation search, but not in the default agent's searches. A named agent can split work only with the same agent.

On upgrade, queued inputs captured under a named personal choice are skipped before the wiki model sees them. Dated inputs captured before a later legacy choice still count as default inputs. Previously published wiki facts are not removed by the upgrade.

## Personal semantic recall

Set `KUMONREN_MEMORY_ENGINE=hindsight-personal`, `KUMONREN_HINDSIGHT_URL` (an HTTPS base URL such as `https://memory.example`, without a trailing slash), and `KUMONREN_HINDSIGHT_KEY` (a separate key of at least 32 characters). Use the Compose `.env` with the base configuration or the hub's Kubernetes Secret. Leave `KUMONREN_HINDSIGHT_LOCAL_HTTP` unset for hosted providers.

Only on a trusted local network, `KUMONREN_HINDSIGHT_LOCAL_HTTP=true` allows cleartext HTTP to exactly `127.0.0.1` or the exact bundled address `http://hindsight:8888`. The Compose memory overlay sets the flag and bundled URL on its internal network. HTTP exposes the key, texts, and search terms to anyone who can observe that traffic.

Trust the provider with personal memory texts and search terms. Use a dedicated provider tenant or instance per installation: the bank names are fixed and a rebuild clears the selected bank. The provider receives personal records and a person's question with only that person's tag. In this mode the default search scope and personal agent recall cover only your own records. If the provider fails or its index is not ready, the hub searches by word in the same personal scope. An explicit team search, including recall in a team conversation, searches that team by word in PostgreSQL. No team query, team record text, or team tag is sent to the provider. No secret store is connected to memory search.

The personal bank is `/v1/default/banks/kumonren-personal`; legacy Hindsight uses `/v1/default/banks/kumonren`. The hub uses the provider's record IDs only, checking current access and reading current text from PostgreSQL. Deletions are retried via the index queue; a deleted record is not returned even before the provider acknowledges it. The queue only has an opaque ID when the record is gone. A team deletion can therefore send a DELETE for that ID to the personal bank, where it is absent and a not-found response counts as success.

## Switch engines and remove old provider data

Changing the personal provider URL also requires a rebuild. Until then, the hub uses personal word search and does not send recall or index changes to the new endpoint. Rotating just the key for the same bank at the same endpoint does not require a rebuild. If the new key selects a different tenant at the same URL, treat it as a provider move: stop the hub's search and indexing during the switch, rebuild before resuming service, and clean up the old tenant separately.

1. Change settings and restart all hub replicas so none writes to the old bank. To return to built-in word search, unset the engine, Hindsight URL and key; remove the Compose memory overlay if it was supplying them. Unsetting just the engine while leaving the URL and key selects legacy Hindsight, not word search.
2. If the new engine is semantic, run `/app/entrypoint.sh run rebuild-memory-index` inside one hub container or pod. The rebuild clears and repopulates the selected bank only when the new engine is Hindsight. Opting in to personal recall does not erase the legacy bank. A rebuild with `postgres` retains the existing legacy cleanup: it tries to empty `kumonren` if the old URL and key are still configured. Leave those settings out if you do not want that legacy cleanup. It does not empty `kumonren-personal`.
3. Keep access to the old provider until cleanup is verified. In its console or API, delete the old bank you used, for example with an authenticated `DELETE /v1/default/banks/kumonren-personal` for personal recall. Verify that the bank no longer holds records before revoking the old key or removing the provider. If both modes were used, verify both banks separately. With a dedicated local Compose provider, you can instead remove its container and `memory-index` volume when neither bank is needed. Follow the provider's retention policy for backups and logs: opt-out stops use of the bank, not retention of data already sent.
