//// Public entry of the delegation module. Other packages import only this file.
////
//// A turn splits its work into parts. Each part is a task of a board and a
//// conversation of its own. This module keeps which parts belong to which turn
//// and until when the turn waits for them. It starts and stops nothing.

import delegation/attempts
import delegation/consultations
import delegation/domain
import delegation/postgres
import delegation/sql
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage

/// The paid request of a synchronous consultation.
pub const consultation_id = domain.consultation_id

pub type Consultation {
  NewQuestion
  Pending
  Answered
  Conflict
  Expired
}

/// The caller holds the live claim and records the question in this same
/// transaction. Only the first insert sets the deadline.
pub fn consult(
  transaction: pog.Connection,
  turn_id: String,
  id: String,
  digest: String,
  seconds: Int,
  target: String,
) -> Result(Consultation, storage.Failure) {
  use added <- result.try(
    sql.add_consultation(transaction, turn_id, id, digest, seconds, target)
    |> result.map_error(storage.failure),
  )
  case added.count {
    1 -> Ok(NewQuestion)
    _ -> consultation(transaction, turn_id, id, digest)
  }
}

pub fn consultation(
  database: pog.Connection,
  turn_id: String,
  id: String,
  digest: String,
) -> Result(Consultation, storage.Failure) {
  use found <- result.map(
    sql.read_consultation(database, turn_id, id)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] if row.digest == digest ->
      case row.answered, row.expired {
        True, _ -> Answered
        False, True -> Expired
        False, False -> Pending
      }
    _ -> Conflict
  }
}

pub const answered = consultations.answered

pub const consulted = consultations.consulted

pub const expire_consultations = consultations.expire

/// The characters of the answer of one part that the lead reads.
pub const answer_limit = 10_000

/// `agent` is "" or `scope/name`. An optional role is task text, not an agent.
pub type Work {
  Work(title: String, instructions: String, agent: String, role: String)
}

/// Work to resume after an interruption. Calls made before instructions and
/// agent were stored have empty strings for both.
pub type Part {
  Part(
    position: Int,
    task_id: String,
    session_id: String,
    title: String,
    instructions: String,
    agent: String,
  )
}

pub type New {
  New(
    lead_turn_id: String,
    call_id: String,
    background: Bool,
    lead_session_id: String,
    person: String,
    team: String,
    digest: String,
    /// `scope/name:number` of the written agent of the turn, "" for none.
    lead_agent: String,
    lead_model: String,
    wait_seconds: Int,
  )
}

pub type Split {
  Split(
    lead_turn_id: String,
    call_id: String,
    background: Bool,
    lead_session_id: String,
    person: String,
    team: String,
    digest: String,
    lead_agent: String,
    /// The signed choice at admission, absent for pre-upgrade calls.
    lead_model: Option(String),
    /// RFC 3339 in UTC.
    deadline: String,
    /// The deadline passed before the split was closed.
    expired: Bool,
    closed: Bool,
    generation: Int,
    parts: List(Part),
  )
}

pub type Refusal {
  /// What the parts or the wait have to be.
  Invalid(rule: String)
  /// This call already requested different work or a different wait mode.
  OtherSplit
  NotStored(storage.Failure)
}

pub fn check(
  parts: List(Work),
  wait_minutes wait_minutes: Int,
) -> Result(Nil, Refusal) {
  domain.check(list.map(parts, fields), wait_minutes)
  |> result.map_error(fn(rule) { Invalid(rule.text) })
}

/// Names what a turn asked for: the same text for the same work only.
pub fn digest(parts: List(Work), wait_minutes wait_minutes: Int) -> String {
  domain.digest(list.map(parts, fields), wait_minutes)
}

fn fields(part: Work) -> domain.Fields {
  #(part.title, part.instructions, part.agent, part.role)
}

/// The task of one part, the same at every try.
pub fn task_id(lead_turn_id: String, call_id: String, position: Int) -> String {
  domain.task_id(lead_turn_id, call_id, position)
}

/// A retry of this call never moves its deadline or adds another part.
pub fn add(
  database: pog.Connection,
  new: New,
  parts: List(Part),
) -> Result(Split, Refusal) {
  use Nil <- result.try(
    domain.nonempty(parts) |> result.map_error(fn(rule) { Invalid(rule.text) }),
  )
  use transaction <- storage.transaction(database, NotStored)
  use added <- result.try(
    sql.add_split(
      transaction,
      new.lead_turn_id,
      new.call_id,
      new.lead_session_id,
      new.person,
      new.team,
      new.digest,
      new.lead_agent,
      new.lead_model,
      new.background,
      new.wait_seconds,
    )
    |> result.map_error(not_stored),
  )
  use _ <- result.try(case added.count == 1 {
    False -> Ok(Nil)
    True ->
      sql.add_parts(
        transaction,
        new.lead_turn_id,
        new.call_id,
        list.map(parts, fn(part) { part.position }),
        list.map(parts, fn(part) { part.task_id }),
        list.map(parts, fn(part) { part.session_id }),
        list.map(parts, fn(part) { part.title }),
        list.map(parts, fn(part) { part.instructions }),
        list.map(parts, fn(part) { part.agent }),
      )
      |> result.replace(Nil)
      |> result.map_error(not_stored)
  })
  use found <- result.try(
    find(transaction, new.lead_turn_id, new.call_id)
    |> result.map_error(NotStored),
  )
  case found {
    None -> Error(NotStored(storage.Defect("the split is gone")))
    Some(split) -> {
      use <- bool.guard(
        split.digest != new.digest || split.background != new.background,
        Error(OtherSplit),
      )
      Ok(split)
    }
  }
}

fn not_stored(error: pog.QueryError) -> Refusal {
  NotStored(storage.failure(error))
}

pub const bind_legacy = attempts.bind_legacy

/// The split of this call in this turn.
pub fn find(
  database: pog.Connection,
  lead_turn_id: String,
  call_id: String,
) -> Result(Option(Split), storage.Failure) {
  use found <- result.map(read(database, postgres.Call(lead_turn_id, call_id)))
  list.first(found) |> option.from_result
}

pub const part_session = postgres.part_session

/// The split that the conversation of an executor works for.
pub fn of_part(
  database: pog.Connection,
  session_id: String,
) -> Result(Option(Split), storage.Failure) {
  use found <- result.map(read(database, postgres.Executor(session_id)))
  list.first(found) |> option.from_result
}

pub const notice_key = attempts.notice_key

pub const executor = attempts.executor

pub const initial = attempts.initial

pub const current = attempts.current

pub const current_attempts = attempts.current_attempts

pub const expected = attempts.expected

pub const previous = attempts.previous

pub const advance = attempts.advance

pub const command = attempts.command

pub const save_command = attempts.save

pub const lock_group = attempts.lock_group

pub const close_seen = attempts.close_seen

/// In the transaction ending a turn. If this is an executor, its commit
/// must be ordered with the lead's last check for missing results.
pub const lock_executor_split = postgres.lock_executor_split

/// With the lead locked, fence executor ends until commit. Returns the
/// session, completion key and expiry of each part that can still report.
pub const lock_background = attempts.lock_background

/// Every split that the turns of this conversation made, closed ones too,
/// the earliest deadline first. Checks no right.
pub fn led_by(
  database: pog.Connection,
  session_id: String,
) -> Result(List(Split), storage.Failure) {
  read(database, postgres.LedBy(session_id))
}

/// The splits that are not closed, the earliest deadline first.
pub fn open(database: pog.Connection) -> Result(List(Split), storage.Failure) {
  read(database, postgres.Open)
}

/// Open background calls whose updates belong to this lead.
pub fn background(
  database: pog.Connection,
  lead_turn_id: String,
) -> Result(List(Split), storage.Failure) {
  read(database, postgres.Background(lead_turn_id))
}

fn read(
  database: pog.Connection,
  selection: postgres.Selection,
) -> Result(List(Split), storage.Failure) {
  use rows <- result.map(postgres.read(database, selection))
  splits(rows, [])
}

// Rows are consecutive by call, in the order the lead gave the work.
fn splits(rows: List(sql.ReadSplitRow), found: List(Split)) -> List(Split) {
  case rows {
    [] -> list.reverse(found)
    [row, ..rest] -> {
      let #(same, remaining) =
        list.split_while(rest, fn(other) {
          other.lead_turn_id == row.lead_turn_id && other.call_id == row.call_id
        })
      let split =
        Split(
          lead_turn_id: row.lead_turn_id,
          call_id: row.call_id,
          background: row.background,
          lead_session_id: row.lead_session_id,
          person: row.person,
          team: row.team,
          digest: row.digest,
          lead_agent: row.lead_agent,
          lead_model: row.lead_model,
          deadline: row.deadline,
          expired: row.expired,
          closed: row.closed,
          generation: row.generation,
          parts: [part(row), ..list.map(same, part)],
        )
      splits(remaining, [split, ..found])
    }
  }
}

fn part(row: sql.ReadSplitRow) -> Part {
  Part(
    row.position,
    row.task_id,
    row.session_id,
    row.title,
    row.instructions,
    row.agent,
  )
}

/// The deadline of the split that this turn may wait for.
pub const open_deadline = postgres.open_deadline

/// How many answers the lead must allow for across all open calls.
pub const open_parts = postgres.open_parts

pub const shared_bills = postgres.shared_bills

/// Once: a closed split stays as it was closed.
pub fn close(
  database: pog.Connection,
  lead_turn_id: String,
  call_id: String,
) -> Result(Nil, storage.Failure) {
  storage.write(database, sql.close_split(_, lead_turn_id, call_id))
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// The task and the conversation of every part that the turns of these
/// conversations made.
pub fn parts_of(
  database: pog.Connection,
  session_ids: List(String),
) -> Result(List(#(String, String)), storage.Failure) {
  sql.parts_of_leads(database, session_ids)
  |> result.map(fn(found) {
    list.map(found.rows, fn(row) { #(row.task_id, row.session_id) })
  })
  |> result.map_error(storage.failure)
}

/// A saved part names its executor before a card or a session choice exists.
pub const bound_parts = postgres.bound_parts

/// Blanks the work of the parts that these conversations made or were.
/// The rows stay: they say who pays for a part.
pub fn erase_titles(
  database: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  storage.write(database, sql.erase_titles(_, session_ids))
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
