//// Erase and log each conversation with its restore record atomically.
//// Retries are safe. Charges and logs stay.

import approval_erasure
import audit
import autonomy_store
import delegation
import erasure.{type Tombstone}
import files
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set
import gleam/string
import history
import hub/browser_tool
import hub/conversation_tree.{Tree}
import hub/loop_meter
import hub/person_answers
import hub/person_content
import hub/person_conversations
import hub/proposal_record
import hub/record
import hub/task_erasure_copies
import images
import mattermost_erasure
import mcp_calls
import memory_erasure
import model_erasure
import people
import pog
import questions
import rights
import session_erasure
import session_machines
import sessions
import storage
import task_disks
import task_erasure
import trigger_erasure
import usage_requests
import webhook_erasure
import wiki_collection

/// Limits for a single retention pass.
pub const pass_limit = 200

const memory_limit = 1000

/// Why not all is deleted. What is deleted stays deleted.
pub type Failure {
  NotStored(storage.Failure)
  /// Turns still run. They were asked to stop: ask again in a moment.
  Busy
  /// Nobody of this id has signed in.
  UnknownPerson
  /// A module could not say or do its part.
  Refused(detail: String)
}

/// For a terminal and a log.
pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    NotStored(failure) -> string.inspect(failure)
    Busy ->
      "turns are still running and were asked to stop: run it again in a moment"
    UnknownPerson -> "no person has this id"
    Refused(detail:) -> detail
  }
}

/// One conversation with its helpers, and theirs. `by` is who asked.
pub fn conversation(
  database: pog.Connection,
  turns: sessions.TurnStore,
  session_id: String,
  by by: audit.Actor,
) -> Result(Nil, Failure) {
  use owner <- result.try(
    rights.session_owner(rights.postgres(database), session_id:)
    |> person_answers.or_local
    |> result.map_error(refused),
  )
  let tree = fn(from) { conversation_tree.of(from, session_id, owner) }
  use Tree(sessions:, ..) <- result.try(stored(tree(database)))
  use Nil <- result.try(stop(database, turns, sessions))
  use transaction <- storage.transaction(database, on_failure: NotStored)
  use Nil <- result.try(stored(session_erasure.lock(transaction, sessions)))
  // Read again: under the lock no further part is made.
  use Tree(sessions: ids, cards:) <- result.try(stored(tree(transaction)))
  use unfinished <- result.try(
    stored(session_erasure.unfinished(transaction, ids)),
  )
  use <- bool.guard(unfinished != [], Error(Busy))
  use disks <- result.try(stored(content(transaction, ids, cards)))
  // The cards are locked now. A run that began meanwhile has their text.
  use begun <- result.try(
    stored(task_erasure.own_runs(transaction, cards, owner)),
  )
  use <- bool.guard(begun != [], Error(Busy))
  use Nil <- result.try(
    stored(erasure.record(transaction, erasure.Conversation(session_id), disks:)),
  )
  let target = record.session_target(owner, session_id)
  record.action(by, Some(owner), "conversation.erased", target, audit.Done)
  |> audit.record_action(transaction, _)
  |> stored
}

/// Erase conversation data and return the sandboxes still to remove.
fn content(
  transaction: pog.Connection,
  ids: List(String),
  part_tasks: List(String),
) -> Result(List(String), storage.Failure) {
  use erased <- result.try(session_erasure.erase(transaction, ids))
  // Fence loop judges before looking up the reservations whose answers to erase.
  use Nil <- result.try(trigger_erasure.of_sessions(transaction, ids))
  use collected <- result.try(wiki_collection.conversations(transaction, ids))
  let turns = list.map(erased, fn(turn) { turn.turn_id })
  // Judges and the automatic approver pay under names made of the turns they read.
  let judged =
    list.flat_map(turns, fn(turn) {
      ["judge-" <> turn, "approval-" <> turn, loop_meter.judge_turn_id(turn)]
    })
  let paid = list.append(collected, list.append(turns, judged))
  use requests <- result.try(usage_requests.of_turns(transaction, paid))
  use Nil <- result.try(model_erasure.erase(transaction, requests))
  use Nil <- result.try(history.erase(transaction, turns))
  use Nil <- result.try(webhook_erasure.turns(transaction, turns))
  use Nil <- result.try(approval_erasure.erase(transaction, turns))
  use Nil <- result.try(questions.erase(transaction, turns))
  use Nil <- result.try(mcp_calls.erase(transaction, turns))
  use Nil <- result.try(images.erase(transaction, turns))
  use Nil <- result.try(files.erase(transaction, ids))
  use Nil <- result.try(proposal_record.of_sessions(transaction, ids))
  use _ <- result.try(erase_memory(transaction, memory_erasure.OfTurns(turns)))
  use Nil <- result.try(task_erasure.evidence(
    transaction,
    session_ids: ids,
    turn_ids: turns,
  ))
  use Nil <- result.try(task_erasure.blank(transaction, part_tasks))
  use Nil <- result.try(delegation.erase_titles(transaction, ids))
  use Nil <- result.try(autonomy_store.erase_sessions(transaction, ids))
  use Nil <- result.map(mattermost_erasure.of_sessions(transaction, ids))
  list.filter_map(erased, fn(turn) { option.to_result(turn.sandbox, Nil) })
}

/// Asks every running turn of these conversations to stop. A turn that no
/// engine holds ends at once; the other ones end within seconds.
fn stop(
  database: pog.Connection,
  turns: sessions.TurnStore,
  ids: List(String),
) -> Result(Nil, Failure) {
  use unfinished <- result.map(
    stored(session_erasure.unfinished(database, ids)),
  )
  use turn <- list.each(unfinished)
  case turn {
    session_erasure.Running(turn_id:, session_id:) -> {
      // Whatever it answers, the transaction looks again.
      let _ = sessions.stop_turn(turns, session_id:, turn_id:)
      Nil
    }
    session_erasure.OperationOpen(..) -> Nil
  }
}

/// Everything of a person who signed in. Disable them first, or they may begin
/// new work meanwhile. Returns how many conversations went.
pub fn person(
  database: pog.Connection,
  turns: sessions.TurnStore,
  person_id: String,
  by by: audit.Actor,
) -> Result(Int, Failure) {
  use everybody <- result.try(
    people.everybody(people.postgres(database))
    |> result.map_error(fn(refusal) { Refused(string.inspect(refusal)) }),
  )
  let known =
    person_id == people.local_user.id
    || list.any(everybody, fn(listed) { listed.person.id == person_id })
  use <- bool.guard(!known, Error(UnknownPerson))
  erase_person(database, turns, person_id, by)
}

fn erase_person(
  database: pog.Connection,
  turns: sessions.TurnStore,
  person_id: String,
  by: audit.Actor,
) -> Result(Int, Failure) {
  use Nil <- result.try(
    stored(person_content.stop_automation(database, person_id)),
  )
  use there <- result.try(stored(person_conversations.of(database, person_id)))
  use erased <- result.try(each(database, turns, there, by))
  use copies <- result.try(
    stored(task_erasure.copy_sessions(database, person_id)),
  )
  use Nil <- result.try(stop(database, turns, copies))
  use Nil <- result.map(rest(database, person_id, by, copies))
  erased
}

/// Every conversation that can go goes. A busy one is told at the end.
fn each(
  database: pog.Connection,
  turns: sessions.TurnStore,
  ids: List(String),
  by: audit.Actor,
) -> Result(Int, Failure) {
  use #(erased, busy) <- result.try(
    list.try_fold(ids, #(0, False), fn(done, id) {
      case conversation(database, turns, id, by:) {
        Ok(Nil) -> Ok(#(done.0 + 1, done.1))
        Error(Busy) -> Ok(#(done.0, True))
        Error(NotStored(_) as failure)
        | Error(Refused(_) as failure)
        | Error(UnknownPerson as failure) -> Error(failure)
      }
    }),
  )
  case busy {
    True -> Error(Busy)
    False -> Ok(erased)
  }
}

/// What a person has beside their conversations.
fn rest(
  database: pog.Connection,
  person_id: String,
  by: audit.Actor,
  copies: List(String),
) -> Result(Nil, Failure) {
  use transaction <- storage.transaction(database, on_failure: NotStored)
  use erased <- result.try(
    stored(task_erasure_copies.remove(transaction, person_id, copies)),
  )
  use <- bool.guard(!erased, Error(Busy))
  // Cards still open have disks. Their rows go before the tasks do.
  use cards <- result.try(
    stored(task_disks.take_board(transaction, "person/" <> person_id)),
  )
  use Nil <- result.try(stored(own_content(transaction, person_id)))
  // The disk of their own agent is named after them.
  let subject = erasure.Person(person_id)
  let disks = [person_id, browser_tool.box_name(person_id), ..cards]
  use Nil <- result.try(stored(erasure.record(transaction, subject, disks:)))
  let target = "person/" <> person_id
  record.action(by, None, "person.erased", target, audit.Done)
  |> audit.record_action(transaction, _)
  |> stored
}

fn own_content(
  transaction: pog.Connection,
  person_id: String,
) -> Result(Nil, storage.Failure) {
  let records = memory_erasure.OfAuthor(person_id)
  use _ <- result.try(erase_memory(transaction, records))
  use Nil <- result.try(session_machines.revoke_of(transaction, person_id))
  use Nil <- result.try(files.erase_card_files(transaction, person_id))
  use Nil <- result.try(proposal_record.of_person(transaction, person_id))
  person_content.erase(transaction, person_id)
}

/// Deletes conversations in which nothing has happened for this many days.
/// Returns how many went.
pub fn quiet_conversations(
  database: pog.Connection,
  days days: Int,
) -> Result(Int, Failure) {
  use candidates <- result.try(stored(quiet(database, days)))
  let turns = sessions.postgres_turns(database)
  // All are tried first: one bad conversation must not keep the ones after it.
  list.map(candidates, fn(id) {
    case conversation(database, turns, id, by: audit.Installation) {
      Ok(Nil) -> Ok(1)
      // It woke up meanwhile.
      Error(Busy) -> Ok(0)
      Error(NotStored(_) as failure)
      | Error(Refused(_) as failure)
      | Error(UnknownPerson as failure) -> Error(failure)
    }
  })
  |> result.all
  |> result.map(int.sum)
}

/// Deletes the saved answers of the curator of skills that are this many days
/// old. No conversation has them.
pub fn old_curations(
  database: pog.Connection,
  days days: Int,
) -> Result(Int, Failure) {
  use transaction <- storage.transaction(database, on_failure: NotStored)
  stored(proposal_record.old_curations(transaction, days:))
}

/// A file is as much a sign of life as a message. One may also be all that a
/// conversation has.
fn quiet(
  database: pog.Connection,
  days: Int,
) -> Result(List(String), storage.Failure) {
  use messages <- result.try(session_erasure.quiet(
    database,
    older_than_days: days,
    limit: pass_limit,
  ))
  use ages <- result.try(files.ages(database, older_than_days: days))
  let #(old, fresh) = list.partition(ages, fn(age) { age.quiet })
  let fresh = set.from_list(list.map(fresh, fn(age) { age.session_id }))
  let old = list.map(old, fn(age) { age.session_id })
  use known <- result.try(session_erasure.known(database, old))
  let known = set.from_list(known)
  // A conversation of a proposal has neither a message nor a file.
  use proposals <- result.map(usage_requests.quiet_proposals(database, days))
  list.filter(messages, fn(id) { !set.contains(fresh, id) })
  |> list.append(list.filter(old, fn(id) { !set.contains(known, id) }))
  |> list.append(proposals)
  |> list.unique
}

/// Deletes memory records that nobody has changed for this many days.
pub fn old_memories(
  database: pog.Connection,
  days days: Int,
) -> Result(Int, Failure) {
  use transaction <- storage.transaction(database, on_failure: NotStored)
  let records = memory_erasure.Unchanged(days:, limit: memory_limit)
  stored(erase_memory(transaction, records))
}

fn erase_memory(
  transaction: pog.Connection,
  which: memory_erasure.Which,
) -> Result(Int, storage.Failure) {
  use ids <- result.try(memory_erasure.erase(transaction, which))
  use Nil <- result.map(memory_evidence(transaction, ids))
  list.length(ids)
}

/// Retract the old revision, including pending work and paid replays.
pub fn memory_evidence(
  transaction: pog.Connection,
  ids: List(String),
) -> Result(Nil, storage.Failure) {
  use keys <- result.try(wiki_collection.memories(transaction, ids))
  use <- bool.guard(keys == [], Ok(Nil))
  use requests <- result.try(usage_requests.of_turns(transaction, keys))
  model_erasure.erase(transaction, requests)
}

/// For a restored database, before any hub runs: does again what was erased
/// after its backup was taken. Returns how many erasures that were.
pub fn again(
  database: pog.Connection,
  tombstones: List(Tombstone),
) -> Result(Int, Failure) {
  let turns = sessions.postgres_turns(database)
  list.try_fold(tombstones, 0, fn(count, tombstone) {
    use applied <- result.try(stored(erasure.is_applied(database, tombstone)))
    use <- bool.guard(applied, Ok(count))
    case tombstone.subject {
      erasure.Conversation(session_id) ->
        conversation(database, turns, session_id, by: audit.Installation)
      // They may have signed up after the backup, and then there is nothing.
      erasure.Person(id) ->
        erase_person(database, turns, id, audit.Installation)
        |> result.replace(Nil)
    }
    |> result.replace(count + 1)
  })
}

fn stored(outcome: Result(value, storage.Failure)) -> Result(value, Failure) {
  result.map_error(outcome, NotStored)
}

fn refused(refusal: rights.Refusal) -> Failure {
  case refusal {
    rights.TryAgain -> NotStored(storage.Unavailable)
    rights.Invalid(_)
    | rights.NotFound
    | rights.Denied
    | rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.Failed(_) -> Refused(string.inspect(refusal))
  }
}
