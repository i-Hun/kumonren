# Synthetic Atlas pair (G0 fixture)

Frozen inputs for the §16.2.1 build-order comparison: two synthetic reports of one
report product, "Atlas", that a person would otherwise compare by hand.

- `atlas-a.json`, `atlas-b.json` — the two reports. Every value is invented; the
  file says so in `notice`. No real store, person, credential or source is behind
  any value. Both contain fields that must never reach a user-facing answer (see
  `forbidden_fields` in the sealed reference); they are part of the fixture on
  purpose.
- `pair.yaml` — digests, sealing parameters and the leak rule. It holds no answer.
- `reference.enc` — the sealed answer key: expected deltas with JSON-pointer
  citations, the one allowed aggregate value, forbidden fields and values, and the
  scoring rule. Plaintext and key live in the G0 bank outside this repository.

Do not edit the two reports: their sha256 is the pair identity. Do not decrypt the
reference into any tracked file. Opening the reference is a judge/operator step,
not an I1 worker step (`pair.yaml: leak_check`).

The manual protocol that uses this pair is `../manual-baseline.md`; the measured
form is `../manual-baseline-form.yaml`.
