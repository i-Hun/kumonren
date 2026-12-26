# ADR-0066: Scheduled maintenance

Status: accepted, 2026-12-24.

## Context

Some work follows from no request of a person. Its failure must be visible, and two copies of the hub must not do it twice.

## Decision

This work runs as Oban jobs inside the hub ([ADR-0043](0043-job-queue-in-postgres.md)). A separate process appears only if a measurement shows that these jobs slow down the requests of people.

Every task has its own queue. Its key is the number of the period since 1970, UTC: hours for an hourly task. Every copy of the hub asks for the current period, and the queue keeps one job per key, so two copies do not run a task twice. A job runs at least once: after a crash it runs again, so every task is safe to repeat. A failed job is tried three times, and the next period tries again. A period in which no hub runs is not made up: the next run takes what is due, up to a thousand holds a run.

`/app/entrypoint.sh run maintenance` (from the source: `gleam run -- maintenance`) shows the last run of each task and the last error.

### Tasks

| Task and queue | Period | Work | Safe to repeat because |
|---|---|---|---|
| `maintenance_unsent_holds` | hour | Returns the money reserved for a model request that was not sent for a day: its hub or engine is gone | A released reservation stays released, and a sent one is refused. A repeat of a released request goes under the next id |
| `maintenance_finished_jobs` | day | Deletes jobs that ended more than 30 days ago | Only ended jobs are deleted |
| `maintenance_spent_images` | hour | Deletes the images of turns that are over ([ADR-0074](0074-images-leave-with-their-turn.md)) | A turn never starts again, and a second deletion finds nothing |
| `maintenance_stray_objects` | hour | Deletes objects that had no record for a day ([ADR-0071](0071-large-bytes-in-s3.md)) | A record cannot take an object that is being deleted, and one that is gone may be deleted again |
| `maintenance_copy_objects` | hour | After a change of the bucket: copies what only the old one has, in up to ten attempts. Fails while the bucket lacks an object | It copies what is missing and deletes nothing |
| `maintenance_old_notices` | day | Deletes notifications of programs that are older than 30 days ([ADR-0067](0067-notifications-for-programs.md)) | They are tried only for a day |
| `maintenance_old_runs` | day | Deletes runs of triggers that ended more than 30 days ago ([ADR-0094](0094-work-that-starts-at-a-time.md)) | A run that ended is read only as history |
| `maintenance_retention` | hour | Deletes what is older than the installation keeps it ([ADR-0103](0103-deletion-and-retention.md)) | What is gone is not due again |

### Looked at and not here

| Need | Where it is, or why not yet |
|---|---|
| Turns that must stop while their engine is silent | The hub closes them every two seconds (`hub/stop_closer`): a person waits for it |
| Sandboxes of ended turns | `hub/sandbox_reaper` |
| Cards of a team board after their turn | `hub/team_board/settle` |
| Goals and deferred starts of cards | `hub/team_board/goal_loop` ([ADR-0076](0076-classic-and-goal-cards.md)) |
| Locks of dead workers | A lease of a turn expires by itself, and Oban frees orphaned jobs |
| Expired approval requests | The clock of the database decides when they are read. Nothing to run |
| Sent requests without a saved answer | The money was possibly spent, so an operator decides: `spend`, then `settle` |
| Model prices | A setting of the installation. The hub does not fetch prices |

## Alternatives

- **A loop in each copy without jobs.** No key and no stored error.
- **A separate process.** One more thing to install. It waits for a measurement that shows a need.
- **Cron of Oban.** One leader asks, but the schedule moves into Elixir ([ADR-0044](0044-gleam-core-elixir-packages.md)).
