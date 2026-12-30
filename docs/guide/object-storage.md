# Object storage

Use a dedicated S3 bucket, or give each installation its own directory in an existing bucket. The hub uses the bucket root when `KUMONREN_S3_PREFIX` is unset or empty. In a shared bucket, choose a separate, non-overlapping prefix such as `kumonren/production`. Use slash-separated segments of ASCII letters, digits, `-`, `.`, `_` or `~`, with no empty segments, `.` or `..`. Do not put a slash at either end. An invalid prefix stops the hub with the name of the setting.

The hub checks and accesses storage under the prefix followed by `/`. It does not treat foreign keys in nested directories or nearby prefixes such as `kumonren/production-old` as Kumonren objects.

In Compose add the S3 settings to `deploy/compose/.env`; in Helm put them in the release Secret. Set `KUMONREN_S3_URL` to the S3 endpoint without a path, and supply `KUMONREN_S3_REGION`, `KUMONREN_S3_BUCKET`, `KUMONREN_S3_ACCESS_KEY` and `KUMONREN_S3_SECRET_KEY`. Compose uses the bundled Garage bucket if you leave the connection settings unset.

## Permissions

For an AWS-style policy and the prefix `kumonren/production`:

- Allow `s3:ListBucket` on `arn:aws:s3:::BUCKET` with `StringEquals` on `s3:prefix` set to `kumonren/production/` (the exact directory **with a trailing slash**).
- Allow `s3:PutObject`, `s3:GetObject` and `s3:DeleteObject` on `arn:aws:s3:::BUCKET/kumonren/production/*`.

For a dedicated root bucket, allow `s3:ListBucket` without the prefix condition and the three object actions on `arn:aws:s3:::BUCKET/*`. Do not use lifecycle rules that expire or archive Kumonren's objects, including in a shared bucket. Anyone who can read the whole bucket can read these files; a prefix is not encryption.

## Move the objects

Stop the old writers and make a [backup](../BACKUP.md). Configure the new bucket or prefix as above. To move within the same connection, set `KUMONREN_S3_OLD_PREFIX` to the old directory or set it **explicitly empty** to move from the root. To move to the root, leave `KUMONREN_S3_PREFIX` empty and set `KUMONREN_S3_OLD_PREFIX` to the old directory.

If the old endpoint, bucket or credentials differ, set all five old connection settings: `KUMONREN_S3_OLD_URL`, `KUMONREN_S3_OLD_REGION`, `KUMONREN_S3_OLD_BUCKET`, `KUMONREN_S3_OLD_ACCESS_KEY` and `KUMONREN_S3_OLD_SECRET_KEY`. With these settings, omitting the old prefix means old root.

Both locations need all the permissions above during the move. Give this installation exclusive write access and keep other installations' managed names out of both locations. Writes go to the new location. Reads can fall back to the old one when the new store reports the key missing. If a scoped read returns Access Denied, the hub lists only that directory and falls back only if the entire listing succeeds and the key is absent. No broader list permission is needed.

The hub starts copying within the hour. Run `/app/entrypoint.sh run bucket` in the hub container and wait for it to report all objects present. Then remove the old settings and restart. For the legacy Compose move from bundled Garage to an external root, set `KUMONREN_S3_OLD_URL=` to turn off the automatic old Garage source. Keep the old data until you have verified reads and made a new backup. Never delete a shared bucket or empty its root to clean up a move.

## Backup and restore scope

A [backup](../BACKUP.md) reads tracked objects from the configured location and, during a move, from the old one as needed. You can restore to a different bucket or prefix. Set the destination S3 connection and prefix in the new `.env` or Helm release Secret. Omit the old storage settings; when restoring to an external root on Compose, explicitly set `KUMONREN_S3_OLD_URL=` to disable the automatic Garage source.

Restore refuses any object under the destination prefix, including nested keys. Objects outside that prefix do not matter, even in a similarly named directory. Without a prefix, the whole bucket must be empty. Use a fresh prefix rather than emptying a shared bucket. Keep it exclusive to the restore, with no concurrent writers: checking emptiness cannot reserve a prefix. Restore requests create-only uploads; this prevents overwrites only on servers that honor the condition. Bundled Garage 2.6.0 does not.
