//// Registrations and one-shot command delivery. The hub resolves
//// the authenticated person's private conversation before selecting a machine.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import pog
import session_activity
import sessions/machines/sql
import sessions/sql as turn_sql
import sessions/store
import storage

pub type Failure {
  Denied
  /// The credential is good, but the hub waits for no answer to this delivery:
  /// the turn was stopped, the claim ended or the answer is there.
  Stale
  Invalid
  Unavailable
}

/// The name is empty where the owner gave none. `seen_at` is when its connector
/// asked last, to the minute, and `None` until it does.
pub type Registered {
  Registered(id: String, name: String, seen_at: Option(Timestamp))
}

/// A command on its way to the machine of `owner`, and the call that wants it.
pub type Delivery {
  Delivery(
    id: String,
    command: String,
    owner: String,
    session_id: String,
    turn_id: String,
    call_id: String,
  )
}

fn random(bytes: Int) -> String {
  crypto.strong_random_bytes(bytes)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn changed(
  write: Result(pog.Returned(Nil), pog.QueryError),
) -> Result(Nil, Failure) {
  case write {
    Ok(pog.Returned(count: 1, ..)) -> Ok(Nil)
    Ok(_) -> Error(Denied)
    Error(_) -> Error(Unavailable)
  }
}

/// The second value is shown exactly once, never stored as given. The name is
/// for the owner alone.
pub fn register(
  db: pog.Connection,
  owner: String,
  name: String,
) -> Result(#(String, String), Failure) {
  let name = string.trim(name)
  use <- bool.guard(
    string.length(name) > 100 || string.contains(name, "\u{0000}"),
    Error(Invalid),
  )
  let id = random(16)
  let credential = "machine_" <> random(32)
  use Nil <- result.map(
    changed(
      storage.write(db, sql.register_machine(
        _,
        id,
        owner,
        store.digest(credential),
        name,
      )),
    ),
  )
  #(id, credential)
}

pub fn list(
  db: pog.Connection,
  owner: String,
) -> Result(List(Registered), Failure) {
  use found <- result.map(
    sql.list_machines(db, owner) |> result.replace_error(Unavailable),
  )
  list.map(found.rows, fn(row) {
    let seen_at = case row.seen_at {
      0 -> None
      seconds -> Some(timestamp.from_unix_seconds(seconds))
    }
    Registered(row.machine_id, row.name, seen_at)
  })
}

pub fn revoke(
  db: pog.Connection,
  owner: String,
  id: String,
) -> Result(Nil, Failure) {
  changed(storage.write(db, sql.revoke_machine(_, owner, id)))
}

/// Shut-out and erasure end all registrations, even those not selected.
pub fn revoke_of(
  db: pog.Connection,
  owner: String,
) -> Result(Nil, storage.Failure) {
  storage.write(db, sql.revoke_owner_machines(_, owner))
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

/// A backup cannot tell us which credentials were revoked after it was taken.
pub fn revoke_every(db: pog.Connection) -> Result(Int, storage.Failure) {
  use deleted <- result.map(
    storage.write(db, sql.revoke_every_machine)
    |> result.map_error(storage.failure),
  )
  deleted.count
}

pub fn select(
  db: pog.Connection,
  owner: String,
  session: String,
  id: String,
) -> Result(Nil, Failure) {
  case id {
    "" -> changed(storage.write(db, sql.clear_choice(_, owner, session)))
    _ ->
      changed(
        storage.write(db, sql.choose_machine(_, owner, session, id, random(16))),
      )
  }
}

/// The machine of this conversation, if its owner selected one.
pub fn chosen(
  db: pog.Connection,
  owner: String,
  session: String,
) -> Result(Option(String), Failure) {
  use found <- result.map(
    sql.chosen_machine(db, owner, session)
    |> result.replace_error(Unavailable),
  )
  list.first(found.rows)
  |> result.map(fn(row) { row.machine_id })
  |> option.from_result
}

/// Lock the session before the turn. Read the inbox in a fresh snapshot so
/// an automated correction that won the lock always prevents delivery.
fn interactive(
  tx: pog.Connection,
  session: String,
  turn: String,
  number: Int,
) -> Result(Bool, Failure) {
  use locked <- result.try(
    turn_sql.lock_claim(tx, turn, session, number, 0)
    |> result.replace_error(Unavailable),
  )
  case locked.rows {
    [turn_sql.LockClaimRow(holds: True, ..)] ->
      session_activity.interactive(tx, turn)
      |> result.replace_error(Unavailable)
    _ -> Ok(False)
  }
}

pub fn offer(
  db: pog.Connection,
  owner: String,
  session: String,
  turn: String,
  number: Int,
  call: String,
  command: String,
) -> Result(String, Failure) {
  use <- bool.guard(!valid(command, 8192), Error(Invalid))
  use tx <- storage.transaction(db, fn(_) { Unavailable })
  use allowed <- result.try(interactive(tx, session, turn, number))
  use <- bool.guard(!allowed, Error(Denied))
  let id = random(16)
  use Nil <- result.map(
    changed(sql.offer_command(
      tx,
      turn,
      number,
      call,
      id,
      command,
      owner,
      session,
    )),
  )
  id
}

fn valid(text: String, limit: Int) -> Bool {
  store.bytes(text) <= limit
  && string.trim(text) != ""
  && !string.contains(text, "\u{0000}")
}

/// Lock the registration first, through commit. A revocation that wins this
/// lock invalidates both a pending delivery and an outstanding answer.
fn with_machine(
  db: pog.Connection,
  credential: String,
  run: fn(pog.Connection, String) -> Result(a, Failure),
) -> Result(a, Failure) {
  use tx <- storage.transaction(db, fn(_) { Unavailable })
  use found <- result.try(
    sql.lock_machine(tx, store.digest(credential))
    |> result.replace_error(Unavailable),
  )
  case found.rows {
    [machine] -> run(tx, machine.machine_id)
    _ -> Error(Denied)
  }
}

fn pending(
  tx: pog.Connection,
  machine: String,
  id: String,
) -> Result(Option(String), Failure) {
  use found <- result.try(
    sql.candidate(tx, machine, id) |> result.replace_error(Unavailable),
  )
  case found.rows {
    [job, ..] -> {
      use allowed <- result.map(interactive(
        tx,
        job.session_id,
        job.turn_id,
        job.claim_number,
      ))
      case allowed {
        True -> Some(job.delivery_id)
        False -> None
      }
    }
    [] -> Ok(None)
  }
}

/// A connector asks every few seconds, mostly for nothing. Only work takes the
/// locks of a delivery.
pub fn claim(
  db: pog.Connection,
  credential: String,
) -> Result(Option(Delivery), Failure) {
  let hash = store.digest(credential)
  use found <- result.try(
    sql.look(db, hash) |> result.replace_error(Unavailable),
  )
  case found.rows {
    [] -> Error(Denied)
    [machine, ..] -> {
      use Nil <- result.try(case machine.unseen {
        True ->
          storage.write(db, sql.mark_seen(_, hash))
          |> result.replace(Nil)
          |> result.replace_error(Unavailable)
        False -> Ok(Nil)
      })
      case machine.waiting {
        True -> deliver(db, credential)
        False -> Ok(None)
      }
    }
  }
}

/// Commit the transition before any command bytes can leave the hub.
fn deliver(
  db: pog.Connection,
  credential: String,
) -> Result(Option(Delivery), Failure) {
  use tx, machine <- with_machine(db, credential)
  use candidate <- result.try(pending(tx, machine, ""))
  case candidate {
    None -> Ok(None)
    Some(id) -> {
      use delivery <- result.map(
        sql.deliver_command(tx, id, machine)
        |> result.replace_error(Unavailable),
      )
      case delivery.rows {
        [row, ..] ->
          Some(Delivery(
            id:,
            command: row.command,
            owner: row.person_id,
            session_id: row.session_id,
            turn_id: row.turn_id,
            call_id: row.call_id,
          ))
        [] -> None
      }
    }
  }
}

pub fn complete(
  db: pog.Connection,
  credential: String,
  id: String,
  answer: String,
) -> Result(Nil, Failure) {
  use <- bool.guard(id == "" || !valid(answer, 16_000), Error(Invalid))
  use tx, machine <- with_machine(db, credential)
  use found <- result.try(pending(tx, machine, id))
  case found {
    None -> Error(Stale)
    Some(_) ->
      case sql.finish_command(tx, id, machine, answer) {
        Ok(pog.Returned(count: 1, ..)) -> Ok(Nil)
        Ok(_) -> Error(Stale)
        Error(_) -> Error(Unavailable)
      }
  }
}

/// Only the dispatching request waits. A missing or expired delivery is
/// terminal, never an invitation to create a replacement.
pub fn poll(db: pog.Connection, id: String) -> Result(Option(String), Failure) {
  use found <- result.try(
    sql.poll_command(db, id) |> result.replace_error(Unavailable),
  )
  case found.rows {
    [] -> Error(Denied)
    [sql.PollCommandRow(""), ..] -> Ok(None)
    [row, ..] -> Ok(Some(row.answer))
  }
}
