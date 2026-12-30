//// Removes the sandbox of every ended turn of a team agent. It is the job of
//// the hub: the key of a turn may not delete. A turn with an open sandbox
//// operation is removed but not marked, so that what a late driver call brings
//// back is removed again. It also removes what an erasure left and
//// the disks of closed cards, and clears terminal turns' exact script mailboxes.

import agent_loop
import audit
import erasure
import ffi
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import hub/person_answers
import hub/record
import hub/sandbox_look.{Box, Report}
import pog
import rights
import sessions
import storage
import task_disks
import wisp

const every_ms = 2000

/// The launcher stops the sandbox and then deletes it.
const answer_ms = 60_000

/// Removes the sandbox of this name. Removing an absent one succeeds.
pub type Remove =
  fn(String) -> Result(Nil, RemoveError)

/// Why a sandbox may still be there.
pub type RemoveError {
  OtherStatus(status: Int)
  NoReply(ffi.HttpFailure)
}

/// Only a verified clear or a known absence completes the mailbox.
pub type ClearError {
  LookFailed(sandbox_look.Failure)
  ClearUnconfirmed(exit_code: Int, timed_out: Bool, cut: Bool)
  SandboxNotAbsent(state: String)
}

pub type Launcher {
  Launcher(
    remove: Remove,
    clear_mailbox: fn(String, String) -> Result(Nil, ClearError),
  )
}

/// The launcher, asked with its own token.
pub fn launcher(url: String, token: String) -> Launcher {
  Launcher(remove: remove(url, token, _), clear_mailbox: fn(name, path) {
    clear(Box(url, token, name), path)
  })
}

fn remove(
  url: String,
  token: String,
  name: String,
) -> Result(Nil, RemoveError) {
  let reply =
    ffi.http_request(
      ffi.HttpDelete,
      url: url <> "/v1/sandboxes/" <> name,
      headers: [#("authorization", "Bearer " <> token)],
      timeout_ms: answer_ms,
    )
  case reply {
    Ok(#(204, _, _)) -> Ok(Nil)
    Ok(#(status, _, _)) -> Error(OtherStatus(status))
    Error(failure) -> Error(NoReply(failure))
  }
}

fn clear(box: sandbox_look.Box, path: String) -> Result(Nil, ClearError) {
  let protocol = agent_loop.script_mailbox
  let command = agent_loop.script_mailbox_clear(path)
  case
    sandbox_look.run(
      box,
      command,
      protocol.clear_seconds,
      protocol.clear_seconds * 1000 + 5000,
    )
  {
    Ok(Report(exit_code:, timed_out: False, cut: False, ..))
      if exit_code == 0 || exit_code == protocol.missing
    -> Ok(Nil)
    Ok(Report(exit_code:, timed_out:, cut:, ..)) ->
      Error(ClearUnconfirmed(exit_code:, timed_out:, cut:))
    // The launcher returns 409 when the sandbox is not running. A stopped
    // sandbox still has a disk; leave its mailbox queued until it can be read.
    Error(sandbox_look.OtherStatus(409)) -> {
      use state <- result.try(
        sandbox_look.state(box) |> result.map_error(LookFailed),
      )
      case state {
        "absent" -> Ok(Nil)
        _ -> Error(SandboxNotAbsent(state))
      }
    }
    Error(sandbox_look.OtherStatus(_) as failure)
    | Error(sandbox_look.NoReply(_) as failure)
    | Error(sandbox_look.InvalidReply as failure) -> Error(LookFailed(failure))
  }
}

fn remove_error_to_string(error: RemoveError) -> String {
  case error {
    OtherStatus(status:) -> "status " <> int.to_string(status)
    NoReply(failure) -> string.inspect(failure)
  }
}

/// Two seconds pass between the end of a pass and the next one.
pub fn supervised(
  database: pog.Connection,
  launcher: Launcher,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(database, launcher, period_ms: every_ms) })
}

/// The first pass comes after `period_ms`. A crash costs one pass.
pub fn start(
  database: pog.Connection,
  launcher: Launcher,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    guarded(fn() { report(pass(database, launcher)) })
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}

/// Asks once for every sandbox that is due. A failure is logged and tried
/// again on the next pass. No transaction is open during the call.
pub fn pass(
  database: pog.Connection,
  launcher: Launcher,
) -> Result(Nil, storage.Failure) {
  use Nil <- result.try(reclaim_scripts(database, launcher))
  let remove = launcher.remove
  use Nil <- result.try(erased(database, remove))
  use Nil <- result.try(closed_cards(database, remove))
  use ended <- result.try(sessions.sandbox_operations.ended(database))
  list.try_each(ended, fn(sandbox) {
    case remove(sandbox.name), sandbox.mark_removed {
      Ok(Nil), Some(mark) ->
        mark(record_removal(_, sandbox.session_id, sandbox.turn_id))
      Ok(Nil), None -> Ok(Nil)
      Error(error), _ -> {
        wisp.log_warning(
          "sandbox "
          <> sandbox.name
          <> " not removed: "
          <> remove_error_to_string(error),
        )
        Ok(Nil)
      }
    }
  })
}

fn reclaim_scripts(
  database: pog.Connection,
  launcher: Launcher,
) -> Result(Nil, storage.Failure) {
  use due <- result.try(sessions.script_mailboxes.due(database))
  use mailbox <- list.try_each(due)
  case launcher.clear_mailbox(mailbox.sandbox_name, mailbox.path) {
    Ok(Nil) -> sessions.script_mailboxes.forget(database, mailbox)
    Error(error) -> {
      wisp.log_warning(
        "script mailbox of turn "
        <> mailbox.turn_id
        <> " not cleared: "
        <> string.inspect(error),
      )
      Ok(Nil)
    }
  }
}

/// The disks of erased people and turns. One stays listed until it is gone.
fn erased(
  database: pog.Connection,
  remove: Remove,
) -> Result(Nil, storage.Failure) {
  use names <- result.try(erasure.pending_disks(database))
  use name <- list.try_each(names)
  case remove(name) {
    Ok(Nil) -> erasure.disk_removed(database, name)
    Error(error) -> {
      wisp.log_warning(
        "erased sandbox "
        <> name
        <> " not removed: "
        <> remove_error_to_string(error),
      )
      Ok(Nil)
    }
  }
}

/// The disk of a card that was closed goes when its last turn has ended. Later
/// messages in its conversations get sandboxes of their own.
fn closed_cards(
  database: pog.Connection,
  remove: Remove,
) -> Result(Nil, storage.Failure) {
  use disks <- result.try(task_disks.closed(database))
  use disk <- list.try_each(disks)
  use released <- result.try(sessions.sandbox_operations.release(
    database,
    disk.name,
  ))
  use <- bool.guard(!released, Ok(Nil))
  case remove(disk.name) {
    Ok(Nil) -> task_disks.forget(database, disk.name)
    Error(error) -> {
      wisp.log_warning(
        "card sandbox "
        <> disk.name
        <> " not removed: "
        <> remove_error_to_string(error),
      )
      Ok(Nil)
    }
  }
}

/// The hub removed it itself, for the owner of the session.
fn record_removal(
  transaction: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  use owner <- result.try(
    rights.session_owner(rights.in_transaction(transaction), session_id:)
    |> person_answers.or_local
    |> result.map_error(fn(refusal) {
      case refusal {
        rights.TryAgain -> storage.Unavailable
        rights.Invalid(_)
        | rights.NotFound
        | rights.Denied
        | rights.TeamExists
        | rights.RoleChanged
        | rights.LastAdministrator
        | rights.AdministratorExists
        | rights.Failed(_) -> storage.Defect(string.inspect(refusal))
      }
    }),
  )
  audit.record_action(
    transaction,
    record.action(
      audit.Installation,
      Some(owner),
      "sandbox.remove",
      "turn/" <> turn_id,
      audit.Done,
    ),
  )
}

fn report(outcome: Result(Nil, storage.Failure)) -> Nil {
  case outcome {
    Ok(Nil) -> Nil
    Error(failure) ->
      case failure {
        storage.Unavailable ->
          wisp.log_warning("sandboxes not removed: the database is unavailable")
        storage.Constraint(_) | storage.Defect(_) ->
          wisp.log_error("sandboxes not removed: " <> string.inspect(failure))
      }
  }
}

/// As in `hub/stop_closer`: a crash of a driver costs one pass, not a restart.
fn guarded(run: fn() -> Nil) -> Nil {
  let monitor = process.spawn_unlinked(run) |> process.monitor
  let down =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive_forever
  case down.reason {
    process.Normal -> Nil
    reason ->
      wisp.log_error("sandboxes not removed: " <> string.inspect(reason))
  }
}
