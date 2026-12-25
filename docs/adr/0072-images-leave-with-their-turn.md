# ADR-0072: Images of a turn are in the bucket and leave with their turn

Status: accepted 2026-12-24. For [#246](https://github.com/i-Hun/kumoren/issues/246). Amends [ADR-0056](0056-images-of-a-turn-in-postgres.md) and [ADR-0066](0066-scheduled-maintenance.md).

## Context
[ADR-0071](0071-large-bytes-in-s3.md) puts large bytes into S3, but images that a turn showed to its model, up to 20 MB for each turn, stayed in PostgreSQL. Nothing deleted them. Only a model request of the same turn can name an image, so after the end of the turn nobody can see it. The owner wants no leftovers.

## Decision
1. **The content is an object.** `images.image` keeps the turn, the digest, the type and the name of the object. The history still names the digest.
2. **The upload comes before the lock.** The hub checks size, signature and the claim, writes the object, locks the turn and looks again. What loses there is a stray and goes after a day.
3. **An hourly task deletes the images of turns that are over.** The history keeps the name, the call and the text of the result. The bytes stay in the bucket for one more day, and in backups as long as they are kept.
4. An image is never changed, as before.

## Alternatives
- **Keep the images for an audit.** Nothing shows them, and the file in the sandbox and the files of the conversation stay.
- **Delete them where a turn ends.** A turn ends in several places, and each new one could forget it.

## Consequences
- A model request with images needs the bucket. The hub asks again for a quarter of a minute, before it reserves money. Then the turn ends with `model_unavailable`.
- Migration `0052` deletes the images that are in the database. A turn that runs during this upgrade and still shows one ends with `unknown_image`.
- A page that shows what the agent looked at would need another rule for how long images stay.
