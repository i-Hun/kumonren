//// The third public file of the skill_hub module: what the curator of skills
//// keeps and its rules. Skill text stays in the registry. A scope
//// is the owner of a skill, as in `skill_hub`.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import registry
import skill_curation.{type Change, type Overrides, type Rejection, type Report}
import skill_hub
import skill_hub/archive as archive_postgres
import skill_hub/curator_run/postgres as run_postgres
import skill_hub/curator_setting/postgres as setting_postgres
import skill_hub/domain
import skill_hub/merge_policy/postgres as merge_postgres
import skill_hub/rebuild_guard
import skill_hub/skill_state/postgres as state_postgres
import skill_hub/store
import storage

pub type Run =
  run_postgres.Run

pub type Archived =
  archive_postgres.Archived

pub type Use =
  state_postgres.Use

pub type MergeReview {
  PendingMerge(changes: List(Change))
  StaleMerge
}

/// A published merge that was never used and no longer matches its versions.
pub const stale_merge_basis = "stale_merge_basis"

/// The files that passed the guard, with what the run reports.
pub type Accepted {
  Accepted(files: List(skill_hub.File), report: Report)
}

/// Whether the answer of a model may replace the skill `name`. `inventory` is
/// what exists, for the evidence of a removal; `target` the most bytes of
/// `SKILL.md`.
pub fn judge(
  name: String,
  old: List(skill_hub.File),
  answer: String,
  inventory inventory: String,
  target target: Int,
) -> Result(Accepted, Rejection) {
  judge_merge(name, [#(name, old)], answer, inventory:, target:)
}

/// The same for skills that become the one called `name`.
pub fn judge_merge(
  name: String,
  sources: List(#(String, List(skill_hub.File))),
  answer: String,
  inventory inventory: String,
  target target: Int,
) -> Result(Accepted, Rejection) {
  let sources =
    list.map(sources, fn(source) {
      #(
        source.0,
        list.map(source.1, fn(file) { domain.File(file.path, file.text) }),
      )
    })
  use decoded <- result.try(rebuild_guard.decode_answer(answer))
  use #(files, report) <- result.map(rebuild_guard.judge(
    name,
    sources,
    decoded,
    inventory:,
    target:,
  ))
  Accepted(
    files: list.map(files, fn(file) { skill_hub.File(file.path, file.text) }),
    report:,
  )
}

/// The groups of `known` names that a model proposes to merge: the name that
/// stays and the names merged into it.
pub fn groups(
  answer: String,
  known: List(String),
) -> Result(List(#(String, List(String))), Rejection) {
  rebuild_guard.decode_groups(answer, known)
}

/// The skill store inside the open transaction of the caller. Imports and
/// proposal decisions own a transaction; call them with `skill_hub.postgres`.
pub fn in_transaction(transaction: pog.Connection) -> skill_hub.Store {
  store.new(store.Within(transaction))
}

/// Archives or restores; whether the state changed. An archived skill is not
/// found, listed for use or read by a turn.
pub fn archive(
  database: pog.Connection,
  scope: String,
  name: String,
  archived archived: Bool,
  run run: Option(String),
  by by: String,
) -> Result(Bool, storage.Failure) {
  state_postgres.archive(database, scope, name, archived, run, by)
}

/// Hold the archive state against changes without waiting for a writer.
pub const try_hold_archive = state_postgres.try_hold_archive

/// The current archive revision and whether the skill is archived. A skill
/// without any archive changes has revision zero and is not archived.
pub fn archive_state(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(#(Int, Bool), storage.Failure) {
  state_postgres.archive_state(database, scope, name)
}

/// Archives or restores only at the revision the caller saw. `None` means
/// that the revision changed; `Some` says whether the state changed.
pub fn archive_if_revision(
  database: pog.Connection,
  scope: String,
  name: String,
  archived archived: Bool,
  revision revision: Int,
  run run: Option(String),
  by by: String,
) -> Result(Option(Bool), storage.Failure) {
  state_postgres.archive_if_revision(
    database,
    scope,
    name,
    archived,
    revision,
    run,
    by,
  )
}

pub fn archived(
  database: pog.Connection,
  scopes: List(String),
) -> Result(List(Archived), storage.Failure) {
  archive_postgres.list(database, scopes)
}

/// A turn read the skill.
pub fn used(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Nil, storage.Failure) {
  state_postgres.used(database, scope, name)
}

pub fn uses(
  database: pog.Connection,
  scopes: List(String),
) -> Result(List(Use), storage.Failure) {
  state_postgres.uses(database, scopes)
}

/// An excluded skill is never rebuilt, merged or archived.
pub fn exclude(
  database: pog.Connection,
  scope: String,
  name: String,
  excluded: Bool,
  by by: String,
) -> Result(Nil, storage.Failure) {
  state_postgres.exclude(database, scope, name, excluded, by)
}

/// Scope and name.
pub fn excluded(
  database: pog.Connection,
  scopes: List(String),
) -> Result(List(#(String, String)), storage.Failure) {
  state_postgres.excluded(database, scopes)
}

pub fn settings(
  database: pog.Connection,
  owner: String,
) -> Result(Overrides, storage.Failure) {
  setting_postgres.read(database, owner)
}

/// Effective rebuild settings and the revision of their installation and owner inputs.
pub const rebuild_policy = setting_postgres.rebuild_policy

/// Re-read both settings while holding out their writers until commit.
pub const locked_rebuild_policy = setting_postgres.locked_rebuild_policy

/// The configured pass intervals of these owners. Unset intervals are absent.
pub const intervals = setting_postgres.intervals

pub fn save_settings(
  database: pog.Connection,
  owner: String,
  wanted: Overrides,
  by by: String,
) -> Result(Nil, storage.Failure) {
  setting_postgres.save(database, owner, wanted, by)
}

/// Whether these distinct skill names can be merged automatically.
pub fn merge_eligible(
  database: pog.Connection,
  scope: String,
  names: List(String),
) -> Result(Bool, storage.Failure) {
  storage.snapshot(database, merge_postgres.eligible(_, scope, names))
  |> result.flatten
}

/// Check the same policy and hold it stable until the open transaction ends.
pub fn locked_merge_eligible(
  transaction: pog.Connection,
  scope: String,
  names: List(String),
) -> Result(Bool, storage.Failure) {
  use check <- with_merge_policy(transaction)
  check(scope, names)
}

/// Holds the policy stable while the caller reads and checks its group.
pub fn with_merge_policy(
  transaction: pog.Connection,
  decide: fn(fn(String, List(String)) -> Result(Bool, storage.Failure)) ->
    Result(a, storage.Failure),
) -> Result(a, storage.Failure) {
  use Nil <- result.try(merge_postgres.lock(transaction))
  decide(fn(scope, names) { merge_postgres.eligible(transaction, scope, names) })
}

/// A shared review also needs each participant to remain unarchived.
pub fn locked_merge_review_eligible(
  transaction: pog.Connection,
  scope: String,
  names: List(String),
) -> Result(Bool, storage.Failure) {
  use eligible <- result.try(locked_merge_eligible(transaction, scope, names))
  use <- bool.guard(!eligible, Ok(False))
  use Nil <- result.try(merge_postgres.lock_archives(transaction))
  use archived <- result.map(archived(transaction, [scope]))
  !list.any(archived, fn(one) { list.contains(names, one.name) })
}

/// The exact target of a pending or permanently stale merge.
pub fn merge_review(
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
) -> Result(Option(MergeReview), storage.Failure) {
  use review <- result.try(run_postgres.merge_review(
    database,
    scope,
    name,
    version,
    stale_merge_basis,
  ))
  case review {
    None -> Ok(None)
    Some(#(True, _)) -> Ok(Some(StaleMerge))
    Some(#(False, changes)) ->
      skill_curation.parse_changes(changes)
      |> result.map(fn(found) { Some(PendingMerge(found)) })
      |> result.replace_error(storage.Defect("invalid pending merge changes"))
  }
}

/// False when the id is taken, or another rebuild of the skill is open.
pub fn start_run(
  database: pog.Connection,
  id: String,
  scope: String,
  kind: String,
  skills: List(String),
  changes: List(Change),
  model: String,
) -> Result(Bool, storage.Failure) {
  run_postgres.start(database, id, scope, kind, skills, changes, model)
}

/// False when the run is not in the state `from`.
pub fn finish_run(
  database: pog.Connection,
  id: String,
  from from: String,
  to to: String,
  report report: Report,
  changes changes: List(Change),
) -> Result(Bool, storage.Failure) {
  run_postgres.finish(database, id, from, to, report, changes)
}

/// Cancel a running rebuild without recording a failure or consuming its id.
pub const cancel_rebuild = run_postgres.cancel_rebuild

pub fn run(
  database: pog.Connection,
  id: String,
) -> Result(Option(Run), storage.Failure) {
  run_postgres.find(database, id)
  |> result.map(fn(found) { option.from_result(list.first(found)) })
}

/// The newest runs of these scopes.
pub fn runs(
  database: pog.Connection,
  scopes: List(String),
  limit: Int,
) -> Result(List(Run), storage.Failure) {
  run_postgres.newest(database, scopes, limit)
}

/// The runs that wait for a version review or for a person to handle a merge.
pub fn proposed_runs(
  database: pog.Connection,
  scope: String,
) -> Result(List(Run), storage.Failure) {
  run_postgres.proposed(database, scope)
}

pub fn failed_rebuilds(
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
) -> Result(Int, storage.Failure) {
  run_postgres.failed_rebuilds(database, scope, name, version)
}

/// Every scope that has a skill.
pub fn scopes(
  database: pog.Connection,
) -> Result(List(String), storage.Failure) {
  registry.skill_scopes(database)
}

/// The size of a text in bytes.
pub fn size(text: String) -> Int {
  rebuild_guard.size(text)
}
