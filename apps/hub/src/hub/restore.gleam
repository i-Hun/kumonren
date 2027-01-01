//// A backup can bring back revoked access and turns that already sent effects.
//// `rights-now` records the latest rights of a running installation. `restored`
//// makes the backup safe before any hub or engine starts.

import approvals
import audit
import autonomy_store
import erasure
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string
import hub/erase
import hub/mattermost/inbox
import hub/restore_policy
import hub/restore_protections
import hub/restored_access
import hub/rights_file.{type Newer}
import mattermost
import memory
import people
import pog
import registry
import rights
import session_sandboxes
import sessions
import simplifile
import skill_restore
import storage
import task_restore
import tasks
import trigger_wakes
import triggers
import wiki_sharing

/// Who is written in the records.
const installation = "installation"

/// Why the rights were not printed, or a step was not done.
pub type Failure {
  FileNotRead(path: String, reason: simplifile.FileError)
  NotARightsFile(path: String, problem: rights_file.FileProblem)
  /// `rights` has no public type for what its store says here.
  RolesNotReached(detail: String)
  PersonKeepsRoles(rights.Refusal)
  SharesNotReached(registry.Refusal)
  PeopleNotReached(people.Refusal)
  ApprovalsNotCancelled(approvals.Refusal)
  /// `sessions` has no public type for what its store says here.
  TurnsNotEnded(detail: String)
  CardsNotBlocked(tasks.Refusal)
  OperationsNotFinished(storage.Failure)
  MattermostNotRestored(mattermost.Failure)
  AccessNotEnded(restored_access.Failure)
  TriggersNotPaused(storage.Failure)
  WakesNotEnded(storage.Failure)
  IndexNotForgotten(memory.Refusal)
  NotCommitted(storage.Failure)
  /// Quarantines of agents and withdrawals from wiki pages.
  MarksNotKept(storage.Failure)
  ProtectionsNotRead(storage.Failure)
  ProtectionsNotKept(restore_protections.Failure)
  PolicyNotKept(restore_policy.Failure)
  /// What was erased, and could not be written down or done again.
  ErasuresNotRead(storage.Failure)
  NotErasedAgain(erase.Failure)
}

/// For the terminal.
pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    FileNotRead(path:, reason:) ->
      path <> ": " <> simplifile.describe_error(reason)
    NotARightsFile(path:, problem:) ->
      path
      <> " is not a rights file, nothing was changed: "
      <> rights_file.problem_to_string(problem)
    RolesNotReached(detail:) | TurnsNotEnded(detail:) -> detail
    AccessNotEnded(failure) -> restored_access.failure_to_string(failure)
    PersonKeepsRoles(refusal) -> string.inspect(refusal)
    CardsNotBlocked(refusal) -> string.inspect(refusal)
    SharesNotReached(refusal) -> string.inspect(refusal)
    PeopleNotReached(refusal) -> string.inspect(refusal)
    ApprovalsNotCancelled(refusal) -> string.inspect(refusal)
    MattermostNotRestored(failure) -> string.inspect(failure)
    IndexNotForgotten(refusal) -> string.inspect(refusal)
    NotErasedAgain(failure) -> erase.failure_to_string(failure)
    PolicyNotKept(failure) -> "restore settings: " <> string.inspect(failure)
    ProtectionsNotRead(failure)
    | ProtectionsNotKept(restore_protections.Store(failure)) ->
      "restore protections: " <> string.inspect(failure)
    ProtectionsNotKept(restore_protections.Autonomy(autonomy_store.TooManyTools)) ->
      "restore autonomy protections: the combined tool approval rules exceed the per-person limit"
    ProtectionsNotKept(restore_protections.Autonomy(autonomy_store.NotStored(
      failure,
    ))) -> "restore autonomy protections: " <> string.inspect(failure)
    ProtectionsNotKept(restore_protections.Autonomy(autonomy_store.InvalidTool)) ->
      "restore autonomy protections: invalid tool rule"
    ProtectionsNotKept(restore_protections.Autonomy(autonomy_store.Locked))
    | ProtectionsNotKept(restore_protections.Autonomy(
        autonomy_store.QuoteTooLong,
      ))
    | ProtectionsNotKept(restore_protections.Autonomy(autonomy_store.NotText)) ->
      "restore autonomy protections: a restriction could not be stored"
    ErasuresNotRead(failure)
    | MarksNotKept(failure)
    | OperationsNotFinished(failure)
    | TriggersNotPaused(failure)
    | WakesNotEnded(failure)
    | NotCommitted(failure) -> string.inspect(failure)
  }
}

/// The current rights as tab separated lines.
pub fn rights_now(database: pog.Connection) -> Result(String, Failure) {
  use roles <- result.try(
    rights.current_roles(database)
    |> result.map_error(fn(error) { RolesNotReached(string.inspect(error)) }),
  )
  let shares = skill_restore.current_shares(database)
  use shares <- result.try(result.map_error(shares, SharesNotReached))
  use everybody <- result.try(
    people.everybody(people.postgres(database))
    |> result.map_error(PeopleNotReached),
  )
  use erased <- result.try(
    erasure.all(database) |> result.map_error(ErasuresNotRead),
  )
  use marks <- result.try(
    rights_file.marks(database) |> result.map_error(MarksNotKept),
  )
  use protections <- result.try(
    restore_protections.lines(database, everybody, erased)
    |> result.map_error(ProtectionsNotRead),
  )
  use policy <- result.map(
    restore_policy.lines(database) |> result.map_error(ProtectionsNotRead),
  )
  let lines =
    list.flatten([
      [["protections", "1"], ["policy", "1"]],
      list.map(roles, fn(held) { ["role", held.0, held.1, held.2] }),
      list.map(shares, fn(share) { ["share", share.0, share.1, share.2] }),
      list.filter_map(everybody, fn(listed) {
        case listed.status == people.Disabled {
          True -> Ok(["disabled", listed.person.id])
          False -> Error(Nil)
        }
      }),
      list.map(erased, fn(one) {
        let kind = erasure.kind(one.subject)
        let id = erasure.id(one.subject)
        ["erased", kind, id, int.to_string(one.erased_at)]
      }),
      marks,
      protections,
      policy,
    ])
  rights_file.write(lines)
}

/// Every step may be run again. After an `Error` the steps before it are done,
/// and the command is run once more. A rights file that does not pass changes
/// nothing.
pub fn restored(
  database: pog.Connection,
  rights_file: Option(String),
) -> Result(String, Failure) {
  use newer <- result.try(case rights_file {
    None -> Ok(None)
    Some(path) -> read(path) |> result.map(Some)
  })
  use #(withdrawn, protections) <- result.try(case newer {
    None ->
      Ok(#(
        "rights: not compared, what was taken away since stays",
        "protections: not compared (no rights file)\n"
          <> "settings: not compared (no rights file)",
      ))
    Some(newer) -> withdraw(database, newer)
  })
  use signed_out <- result.try(
    people.sign_everyone_out(database) |> result.map_error(PeopleNotReached),
  )
  use access <- result.try(
    restored_access.end(database) |> result.map_error(AccessNotEnded),
  )
  // One removed since the backup would start again.
  use paused <- result.try(
    triggers.pause_every(database) |> result.map_error(TriggersNotPaused),
  )
  use wakes <- result.try(
    trigger_wakes.restore(database) |> result.map_error(WakesNotEnded),
  )
  use cancelled <- result.try(
    approvals.cancel_all(database) |> result.map_error(ApprovalsNotCancelled),
  )
  // What the backup calls unfinished may have run since, and sent its mail.
  use cards <- result.try(
    task_restore.hold_agent_cards(database)
    |> result.map_error(CardsNotBlocked),
  )
  use ended <- result.try(
    sessions.end_unfinished(database)
    |> result.map_error(fn(error) { TurnsNotEnded(string.inspect(error)) }),
  )
  use finished <- result.try(
    session_sandboxes.finish_all(database)
    |> result.map_error(OperationsNotFinished),
  )
  // After the turns ended, so that nothing keeps a conversation busy.
  use erased <- result.try(case newer {
    None -> Ok("erasures: not compared, what was erased since is back")
    Some(newer) ->
      erase.again(database, newer.erased)
      |> result.map(fn(count) {
        "erasures: " <> int.to_string(count) <> " done again"
      })
      |> result.map_error(NotErasedAgain)
  })
  use held <- result.try(
    wiki_sharing.hold_all(database) |> result.map_error(MarksNotKept),
  )
  use bot <- result.try(
    mattermost.restored(database, overlap_ms: inbox.overlap_ms)
    |> result.map_error(MattermostNotRestored),
  )
  use _ <- result.map(
    memory.forget_index(database) |> result.map_error(IndexNotForgotten),
  )
  list.flatten([
    [
      withdrawn,
      protections,
      "sign-in: "
        <> int.to_string(signed_out.sessions)
        <> " browser sessions ended, "
        <> int.to_string(signed_out.people)
        <> " people have to sign in again",
    ],
    access,
    [
      "triggers: " <> int.to_string(paused) <> " paused",
      "wakes: " <> int.to_string(wakes) <> " ended",
      "approvals: " <> int.to_string(cancelled) <> " cancelled",
      "cards: " <> int.to_string(cards) <> " blocked",
      "turns: " <> int.to_string(ended) <> " ended",
      "sandbox operations: " <> int.to_string(finished) <> " finished",
      erased,
      "team wiki: "
        <> int.to_string(held)
        <> " links wait for their owner to confirm",
      "mattermost: "
        <> int.to_string(bot.codes)
        <> " link codes deleted, "
        <> int.to_string(bot.links)
        <> " accounts unlinked, "
        <> int.to_string(bot.posts)
        <> " posts closed, "
        <> int.to_string(bot.cards)
        <> " card questions dropped, "
        <> int.to_string(bot.rooms)
        <> " shared channels closed, "
        <> int.to_string(bot.destinations)
        <> " threads for output removed",
      "memory index: to be built again",
    ],
  ])
  |> string.join("\n")
}

/// What the file does not have is taken away, in one transaction.
fn withdraw(
  database: pog.Connection,
  newer: Newer,
) -> Result(#(String, String), Failure) {
  use transaction <- storage.long_transaction(
    database,
    on_failure: NotCommitted,
  )
  use roles <- result.try(
    rights.limit_roles_in(transaction, newer.roles, installation)
    |> result.map_error(fn(error) { RolesNotReached(string.inspect(error)) }),
  )
  use shares <- result.try(
    skill_restore.limit_shares(transaction, newer.shares, installation)
    |> result.map_error(SharesNotReached),
  )
  use everybody <- result.try(
    people.everybody(people.in_transaction(transaction))
    |> result.map_error(PeopleNotReached),
  )
  use disabled <- result.try(disable(transaction, everybody, newer.disabled))
  use redone <- result.try(
    rights_file.redo(transaction, newer, installation)
    |> result.map_error(MarksNotKept),
  )
  use protections <- result.try(case newer.protections {
    None -> Ok("protections: not compared (older rights file)")
    Some(marks) ->
      restore_protections.reconcile(
        transaction,
        marks,
        everybody,
        newer.erased,
        installation,
      )
      |> result.map_error(ProtectionsNotKept)
      |> result.replace("protections: reconciled with the rights file")
  })
  use policy <- result.map(case newer.policy {
    None -> Ok("settings: not compared (older rights file)")
    Some(marks) ->
      restore_policy.reconcile(transaction, marks, installation)
      |> result.map_error(PolicyNotKept)
  })
  #(
    "rights: "
      <> int.to_string(roles)
      <> " roles withdrawn or lowered, "
      <> int.to_string(shares)
      <> " shares taken back, "
      <> int.to_string(disabled)
      <> " people disabled, "
      <> rights_file.redone(redone),
    protections <> "\n" <> policy,
  )
}

/// The number of people who were not disabled before. Unknown people and the
/// local user, who cannot be disabled, are passed over.
fn disable(
  transaction: pog.Connection,
  everybody: List(people.Listed),
  ids: List(String),
) -> Result(Int, Failure) {
  let store = people.in_transaction(transaction)
  let listed = set.from_list(ids)
  let found =
    list.filter(everybody, fn(one) {
      set.contains(listed, one.person.id)
      && one.person.id != people.local_user.id
    })
  use _ <- result.map(
    list.try_each(found, fn(one) {
      let person = one.person.id
      use _ <- result.try(case one.status == people.Disabled {
        True -> Ok(Nil)
        False ->
          people.disable(store, person_id: person, by: audit.Installation)
          |> result.map_error(PeopleNotReached)
      })
      rights.remove_person(
        rights.in_transaction(transaction),
        member: person,
        by: installation,
      )
      |> result.map_error(PersonKeepsRoles)
    }),
  )
  list.count(found, fn(one) { one.status != people.Disabled })
}

fn read(path: String) -> Result(Newer, Failure) {
  use text <- result.try(
    simplifile.read(path) |> result.map_error(FileNotRead(path, _)),
  )
  rights_file.parse(text) |> result.map_error(NotARightsFile(path, _))
}
