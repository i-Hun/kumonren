//// Public entry of the delegation module. Other packages import only this file.
////
//// A turn splits its work into parts. Each part is a task of a board and a
//// conversation of its own. This module keeps which parts belong to which turn
//// and until when the turn waits for them. It starts and stops nothing.

import delegation/domain
import delegation/postgres
import delegation/sql
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage

/// The characters of the answer of one part that the lead reads.
pub const answer_limit = 10_000

/// One part as the turn asks for it. `agent` is "" or `scope/name`.
pub type Work {
  Work(title: String, instructions: String, agent: String)
}

/// One part as it is stored.
pub type Part {
  Part(position: Int, task_id: String, session_id: String, title: String)
}

pub type New {
  New(
    lead_turn_id: String,
    lead_session_id: String,
    person: String,
    team: String,
    digest: String,
    /// `scope/name:number` of the written agent of the turn, "" for none.
    lead_agent: String,
    wait_seconds: Int,
  )
}

pub type Split {
  Split(
    lead_turn_id: String,
    lead_session_id: String,
    person: String,
    team: String,
    digest: String,
    lead_agent: String,
    /// RFC 3339 in UTC.
    deadline: String,
    /// The deadline passed before the split was closed.
    expired: Bool,
    closed: Bool,
    parts: List(Part),
  )
}

pub type Refusal {
  /// What the parts or the wait have to be.
  Invalid(rule: String)
  /// The turn has split other work already.
  OtherSplit
  NotStored(storage.Failure)
}

pub fn check(
  parts: List(Work),
  wait_minutes wait_minutes: Int,
) -> Result(Nil, Refusal) {
  let texts =
    list.map(parts, fn(part) { #(part.title, part.instructions, part.agent) })
  domain.check(texts, wait_minutes)
  |> result.map_error(fn(rule) { Invalid(rule.text) })
}

/// Names what a turn asked for: the same text for the same work only.
pub fn digest(parts: List(Work), wait_minutes wait_minutes: Int) -> String {
  parts
  |> list.map(fn(part) { #(part.title, part.instructions, part.agent) })
  |> domain.digest(wait_minutes)
}

/// The task of one part, the same at every try.
pub fn task_id(lead_turn_id: String, position: Int) -> String {
  domain.task_id(lead_turn_id, position)
}

/// Stores a split with all its parts, or gives the one that the turn has. A
/// repeat never moves the deadline and adds no part.
pub fn add(
  db: pog.Connection,
  new: New,
  parts: List(Part),
) -> Result(Split, Refusal) {
  use tx <- storage.transaction(db, NotStored)
  let New(
    lead_turn_id:,
    lead_session_id:,
    person:,
    team:,
    digest:,
    lead_agent:,
    wait_seconds:,
  ) = new
  use added <- result.try(
    postgres.add_split(
      tx,
      lead_turn_id,
      lead_session_id,
      person,
      team,
      digest,
      lead_agent,
      wait_seconds,
    )
    |> result.map_error(NotStored),
  )
  use _ <- result.try(case added {
    False -> Ok(Nil)
    True ->
      list.try_each(parts, fn(part) {
        postgres.add_part(
          tx,
          lead_turn_id,
          part.position,
          part.task_id,
          part.session_id,
          part.title,
        )
      })
      |> result.map_error(NotStored)
  })
  use found <- result.try(find(tx, lead_turn_id) |> result.map_error(NotStored))
  case found {
    None -> Error(NotStored(storage.Defect("the split is gone")))
    Some(split) -> {
      use <- bool.guard(split.digest != digest, Error(OtherSplit))
      Ok(split)
    }
  }
}

/// The split of a turn.
pub fn find(
  db: pog.Connection,
  lead_turn_id: String,
) -> Result(Option(Split), storage.Failure) {
  use found <- result.try(postgres.split(db, lead_turn_id))
  case found {
    None -> Ok(None)
    Some(row) -> {
      use parts <- result.map(postgres.parts(db, lead_turn_id))
      let parts =
        list.map(parts, fn(part) {
          Part(part.position, part.task_id, part.session_id, part.title)
        })
      Some(Split(
        lead_turn_id: row.lead_turn_id,
        lead_session_id: row.lead_session_id,
        person: row.person,
        team: row.team,
        digest: row.digest,
        lead_agent: row.lead_agent,
        deadline: row.deadline,
        expired: row.expired,
        closed: row.closed,
        parts:,
      ))
    }
  }
}

/// The split that the conversation of an executor works for.
pub fn of_part(
  db: pog.Connection,
  session_id: String,
) -> Result(Option(Split), storage.Failure) {
  use found <- result.try(postgres.split_of_part(db, session_id))
  case found {
    None -> Ok(None)
    Some(lead_turn_id) -> find(db, lead_turn_id)
  }
}

/// The splits that are not closed, the earliest deadline first.
pub fn open(db: pog.Connection) -> Result(List(Split), storage.Failure) {
  use turns <- result.try(postgres.open_splits(db))
  use found <- result.map(list.try_map(turns, find(db, _)))
  option.values(found)
}

/// The deadline of the split that this turn may wait for.
pub fn open_deadline(
  db: pog.Connection,
  lead_turn_id: String,
) -> Result(Option(String), storage.Failure) {
  use found <- result.map(postgres.split(db, lead_turn_id))
  case found {
    Some(row) if !row.closed -> Some(row.deadline)
    Some(_) | None -> None
  }
}

/// Once: a closed split stays as it was closed.
pub fn close(
  db: pog.Connection,
  lead_turn_id: String,
) -> Result(Nil, storage.Failure) {
  postgres.close(db, lead_turn_id)
}

/// The task and the conversation of every part that the turns of these
/// conversations made.
pub fn parts_of(
  db: pog.Connection,
  session_ids: List(String),
) -> Result(List(#(String, String)), storage.Failure) {
  sql.parts_of_leads(db, session_ids)
  |> result.map(fn(found) {
    list.map(found.rows, fn(row) { #(row.task_id, row.session_id) })
  })
  |> result.map_error(storage.failure)
}

/// Blanks the titles of the parts that these conversations made or were
/// (ADR-0103). The rows stay: they say who pays for a part.
pub fn erase_titles(
  tx: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_titles(tx, session_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
