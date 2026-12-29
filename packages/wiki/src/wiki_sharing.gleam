//// An owner links one shared-section project to one destination. A lease
//// belongs to this exact link, switch state, page version and team guidance.

import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string
import pog
import storage
import wiki
import wiki/merge
import wiki/sharing/sql
import wiki/store/read

pub type Fact {
  Fact(id: String, field: String, value: String, published: Bool)
}

pub type Link {
  Link(
    page: String,
    team: String,
    project: String,
    review: Bool,
    facts: List(Fact),
  )
}

pub type Job {
  Job(
    page: String,
    person: String,
    team: String,
    version: Int,
    guidance: String,
    lease: String,
  )
}

pub type Authorize =
  fn(pog.Connection, String) -> Result(Bool, storage.Failure)

fn scope(person: String) -> String {
  "personal/" <> person
}

fn run(query: Result(a, pog.QueryError)) -> Result(a, storage.Failure) {
  result.map_error(query, storage.failure)
}

fn checked(query: Result(a, pog.QueryError)) -> Result(a, wiki.Refusal) {
  run(query) |> result.map_error(wiki.Failed)
}

fn present(count: Int) -> Result(Nil, wiki.Refusal) {
  case count {
    0 -> Error(wiki.NotFound)
    _ -> Ok(Nil)
  }
}

fn permitted(
  db: pog.Connection,
  team: String,
  authorize: Authorize,
) -> Result(Nil, wiki.Refusal) {
  use <- bool.guard(!string.starts_with(team, "team/"), Error(wiki.NotFound))
  use allowed <- result.try(
    authorized(db, team, authorize) |> result.map_error(wiki.Failed),
  )
  case allowed {
    True -> Ok(Nil)
    False -> Error(wiki.NotFound)
  }
}

// A role change while we wait for the wiki must win. The hub then holds
// the role lock from its fresh check until this transaction ends.
fn authorized(
  db: pog.Connection,
  team: String,
  authorize: Authorize,
) -> Result(Bool, storage.Failure) {
  use locked <- result.try(run(sql.lock_team(db, team)))
  use <- bool.guard(locked.count == 0, Ok(False))
  authorize(db, team)
}

pub fn link(
  database: pog.Connection,
  person: String,
  page: String,
  team: String,
  project: String,
  review: Bool,
  authorize: Authorize,
) -> Result(Nil, wiki.Refusal) {
  use <- bool.guard(
    project == ""
      || string.code_unit_size(project) > 63
      || !list.all(string.to_graphemes(project), string.contains(
      "abcdefghijklmnopqrstuvwxyz0123456789-",
      _,
    )),
    Error(wiki.Invalid("project")),
  )
  use db <- storage.transaction(database, on_failure: wiki.Failed)
  use Nil <- result.try(permitted(db, team, authorize))
  let owner = scope(person)
  use locked <- result.try(checked(sql.lock_page(db, page, owner)))
  use Nil <- result.try(present(locked.count))
  use linked <- result.try(
    checked(sql.link(db, page, owner, team, project, review)),
  )
  present(linked.count)
}

pub fn unlink(
  db: pog.Connection,
  person: String,
  page: String,
) -> Result(Nil, wiki.Refusal) {
  use removed <- result.try(
    checked(storage.write(db, sql.unlink(_, page, scope(person)))),
  )
  present(removed.count)
}

pub fn guide(
  database: pog.Connection,
  team: String,
  guidance: String,
  authorize: Authorize,
) -> Result(Nil, wiki.Refusal) {
  use <- bool.guard(
    string.code_unit_size(guidance) > 500,
    Error(wiki.Invalid("guidance")),
  )
  use db <- storage.transaction(database, on_failure: wiki.Failed)
  use Nil <- result.try(permitted(db, team, authorize))
  use changed <- result.try(checked(sql.guide(db, team, guidance)))
  present(changed.count)
}

pub fn guidance(
  db: pog.Connection,
  team: String,
) -> Result(String, wiki.Refusal) {
  use found <- result.try(checked(sql.guidance(db, team)))
  case found.rows {
    [row, ..] -> Ok(row.guidance)
    [] -> Error(wiki.NotFound)
  }
}

pub fn links(
  db: pog.Connection,
  person: String,
) -> Result(List(Link), wiki.Refusal) {
  use found <- result.map(checked(sql.links(db, scope(person))))
  found.rows
  |> list.group(fn(row) { row.page_id })
  |> dict.values
  |> list.filter_map(fn(rows) {
    use first <- result.map(list.first(rows))
    let facts =
      list.filter_map(rows, fn(row) {
        case row.id {
          "" -> Error(Nil)
          id -> Ok(Fact(id, row.field, row.value, row.published))
        }
      })
    Link(first.page_id, first.team, first.project, first.review, facts)
  })
}

pub fn destination(
  db: pog.Connection,
  person: String,
  id: String,
) -> Result(String, wiki.Refusal) {
  use found <- result.try(checked(sql.destination(db, id, scope(person))))
  case found.rows {
    [row, ..] -> Ok(row.team)
    [] -> Error(wiki.NotFound)
  }
}

pub fn decide(
  database: pog.Connection,
  person: String,
  id: String,
  publish: Bool,
  authorize: Authorize,
) -> Result(Nil, wiki.Refusal) {
  case publish {
    False -> {
      use gone <- result.try(
        checked(storage.write(database, sql.revoke(_, id, scope(person)))),
      )
      present(gone.count)
    }
    True -> {
      use db <- storage.transaction(database, on_failure: wiki.Failed)
      use team <- result.try(destination(db, person, id))
      use Nil <- result.try(permitted(db, team, authorize))
      use saved <- result.try(checked(sql.confirm(db, id, scope(person), team)))
      present(saved.count)
    }
  }
}

/// Claim contains no page content. The worker checks authority before reading
/// a single person's current statements, never a batch of personal pages.
/// For a restored database: no team sees a fact until its owner confirms it
/// again. How many links were held.
pub fn hold_all(database: pog.Connection) -> Result(Int, storage.Failure) {
  use found <- result.map(
    sql.hold_all(database) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row, ..] -> row.held
    [] -> 0
  }
}

pub fn claim(db: pog.Connection) -> Result(Option(Job), storage.Failure) {
  use found <- result.map(run(storage.write(db, sql.claim)))
  case found.rows {
    [] -> None
    [row, ..] ->
      Some(Job(
        row.page_id,
        string.drop_start(row.scope, 9),
        row.team,
        row.version,
        row.guidance,
        row.lease,
      ))
  }
}

/// Admission can be called with a pool between attempts, or with the
/// transaction holding a reservation or saving an answer.
pub fn active(
  database: pog.Connection,
  job: Job,
  authorize: Authorize,
) -> Result(Bool, storage.Failure) {
  use db <- storage.transaction(database, on_failure: fn(failure) { failure })
  active_in(db, job, authorize)
}

fn active_in(
  db: pog.Connection,
  job: Job,
  authorize: Authorize,
) -> Result(Bool, storage.Failure) {
  use allowed <- result.try(authorized(db, job.team, authorize))
  use <- bool.guard(!allowed, Ok(False))
  use locked <- result.map(
    run(sql.active(
      db,
      job.page,
      job.lease,
      job.team,
      scope(job.person),
      job.version,
      job.guidance,
    )),
  )
  locked.count == 1
}

pub fn inputs(
  database: pog.Connection,
  job: Job,
  authorize: Authorize,
) -> Result(Option(List(String)), storage.Failure) {
  use db <- storage.transaction(database, on_failure: fn(failure) { failure })
  use live <- result.try(active_in(db, job, authorize))
  use <- bool.guard(!live, Ok(None))
  use facts <- result.try(read.current(db, job.page))
  use verified <- result.map(run(sql.verified(db, job.page, job.version)))
  let whole =
    list.map(verified.rows, fn(row) { #(row.source, row.text, row.topic) })
    |> set.from_list
  Some(shareable(facts, whole))
}

// A complete-looking excerpt can still be about a salary or a meeting.
// No collector topic identifies versions unambiguously. The owner's own
// words still go through the same whole-statement grammar as every excerpt.
fn eligible(fact: merge.Fact) -> Bool {
  case fact.by_person, fact.topic, fact.text {
    True, "", _ -> True
    False, "deadline", "Deadline: " <> _ -> True
    False, "status", "Release status: " <> _ -> True
    _, _, _ -> False
  }
}

fn shareable(
  facts: List(merge.Fact),
  whole: set.Set(#(String, String, String)),
) -> List(String) {
  let current = merge.current(facts)
  // A second citation must not wash away a conflicting classification.
  let excluded =
    list.fold(current, set.new(), fn(excluded, fact) {
      let proven =
        fact.by_person
        || set.contains(whole, #(fact.source, fact.text, fact.topic))
      case proven && eligible(fact) {
        True -> excluded
        False -> set.insert(excluded, fact.text)
      }
    })
  list.filter_map(current, fn(fact) {
    case set.contains(excluded, fact.text) {
      True -> Error(Nil)
      False -> Ok(fact.text)
    }
  })
}

/// A stale lease cannot replace a newer decision. Vetoes are applied in the
/// same transaction, even when a paid answer was replayed after relinking.
pub fn finish(
  database: pog.Connection,
  job: Job,
  facts: List(#(String, String)),
  authorize: Authorize,
) -> Result(Int, storage.Failure) {
  use db <- storage.transaction(database, on_failure: fn(failure) { failure })
  use live <- result.try(active_in(db, job, authorize))
  use <- bool.guard(!live, Ok(0))
  use _ <- result.try(run(sql.finish(db, job.page, job.lease, job.version)))
  use <- bool.guard(facts == [], Ok(0))
  let #(fields, values) = list.unzip(facts)
  use saved <- result.map(run(sql.contribute(db, job.page, fields, values)))
  saved.count
}
