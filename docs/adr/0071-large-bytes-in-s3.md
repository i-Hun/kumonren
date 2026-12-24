# ADR-0071: Large bytes are in an S3 bucket

Status: accepted by the owner 2026-12-24. For [#246](https://github.com/i-Hun/kumoren/issues/246). Supersedes [ADR-0052](0052-no-object-storage-yet.md). Amends [ADR-0029](0029-backup-and-restore-topology.md), [ADR-0056](0056-images-of-a-turn-in-postgres.md), [ADR-0058](0058-files-of-a-conversation.md) and [ADR-0066](0066-scheduled-maintenance.md).

## Context
Files of conversations are up to 1 GB for a person and were in PostgreSQL. There they make the database, its log and each of its dumps grow. ADR-0052 left the choice to the first feature with large files, and this is the one. The owner wants every installation to use S3 from the start, no leftovers in the database or in the bucket, and a change from the local server to a real one by giving its keys.

## Decision
1. **The bytes are in one bucket, the record is in PostgreSQL.** `files.file` keeps the owner, the name, the size and the name of the object. Images of a turn follow. Skills, messages and results stay in the database: they are small text that it searches and joins.
2. **Only the hub talks to the bucket.** There are no signed links, so a file has one way out, behind our check of rights.
3. **An object is written once** under the SHA-256 of its content and 16 random bytes. The same content sent twice makes two objects, so nobody counts references. The hub compares the digest at each read.
4. **No leftovers.** `objects.stray` names every object without a record: before its first byte is sent, and again from the transaction that deletes its record. The record takes the object over in its own transaction. An hourly task deletes what has been a stray for a day. So neither a crash, a refused file nor a removed one leaves bytes that nobody knows.
5. **Any S3 server.** Five settings: `KUMOREN_S3_URL`, `_REGION`, `_BUCKET`, `_ACCESS_KEY`, `_SECRET_KEY`. The hub writes, reads and deletes a small object before it starts, so a wrong key stops it with the reason. If the server is only away, the hub starts, and files answer `try_again`.
6. **Compose brings Garage**, one small process beside the database. It is one node on one disk: a stand-in for a trial. A chart takes the five settings and brings no server.
7. **A change needs only the new settings.** In Compose they go into `.env`. Elsewhere the old ones move to `KUMOREN_S3_OLD_*`. The hub writes to the new bucket at once and still reads from the old one. The hourly task moves the rest: an object leaves the old bucket only after the new one has it.
8. **A backup copies the objects too** ([Backup](../BACKUP.md)). They never change, so it takes only new ones.

## Alternatives
- **Stay in PostgreSQL.** One service less, and a dump holds everything from one moment. But every full dump repeats all bytes, every fifteen minutes.
- **MinIO as the local server.** The best known one, but its open edition is archived since April 2026.
- **A directory on the disk of the hub.** It ties the hub to one node, and a second hub would not see the files.
- **One object for equal contents.** Less space, but a deletion would have to count owners, and an upload beside it could lose its bytes.
- **Find leftovers by comparing the bucket with the database.** No table of strays, but it reads everything each time and cannot tell a leftover from an upload that has just begun.
- **Copy the bucket with a tool before the change.** The operator would stop the hub or lose what came meanwhile.
- **A client from Hex.** Three requests and a list need about fifty lines of signature.

## Consequences
- An installation has one more service, and the file calls need it. Conversations work without it.
- A removed file stays in the bucket for up to a day and an hour, and in backups as long as they are kept.
- The bucket belongs to one installation. A restore takes an empty one, or leftovers would stay there that nobody knows.
- An upload to the hub is held in memory once, up to 10 MB, as before.
- The bytes are as safe as the server. Encryption at rest and versions of the bucket are the choice of the operator.
- Migration `0050` cannot take bytes out of the database. It stops if there are files from the first day of ADR-0058.
