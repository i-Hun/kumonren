//// What is written. Every change of a page holds its row lock, so two writers
//// never make the same version.

import gleam/bool
import gleam/list
import gleam/result
import pog
import storage
import wiki/merge.{type Fact, Fact}
import wiki/store/read
import wiki/store/sql
import wiki_page as page

pub type Stopped {
  Missing
  Overtaken
  Exists(id: String)
  Deleted
  /// The page would hold too many statements.
  Full
  Broken(storage.Failure)
}

/// The most statements of a page.
pub const statement_limit = 100

pub type Claim {
  Claim(
    id: String,
    scope: String,
    kind: page.Kind,
    agent: String,
    title: String,
    digest: String,
  )
}

pub fn create(
  database: pog.Connection,
  wanted: Claim,
  statements: List(#(String, String)),
  person: String,
) -> Result(String, Stopped) {
  use transaction <- transaction(database)
  use claimed <- result.try(claim(transaction, wanted))
  use <- bool.guard(
    claimed.version > 0 && claimed.title != "",
    Error(Exists(claimed.id)),
  )
  let #(statements, _) = merge.by_person([], statements)
  use Nil <- result.map(add(
    transaction,
    claimed.id,
    person,
    wanted.title,
    statements,
  ))
  claimed.id
}

pub fn record(
  database: pog.Connection,
  wanted: Claim,
  given: List(#(String, String)),
) -> Result(String, Stopped) {
  use transaction <- transaction(database)
  use claimed <- result.try(claim(transaction, wanted))
  use <- bool.guard(claimed.deleted, Error(Deleted))
  use current <- result.try(current(transaction, claimed.id))
  use withdrawn <- result.try(run(sql.withdrawn(transaction, claimed.id, "")))
  let withdrawn = list.map(withdrawn.rows, fn(row) { row.source })
  let next = merge.automatic(current, given, withdrawn:)
  use <- bool.guard(list.length(next) > statement_limit, Error(Full))
  case claimed.version > 0 && claimed.title != "" && next == current {
    True ->
      run(sql.confirm(transaction, claimed.id)) |> result.replace(claimed.id)
    False ->
      add(transaction, claimed.id, "", title(claimed, wanted), next)
      |> result.replace(claimed.id)
  }
}

pub fn collect(
  transaction: pog.Connection,
  wanted: Claim,
  text: String,
  source: String,
  topic: String,
) -> Result(Bool, Stopped) {
  use claimed <- result.try(claim(transaction, wanted))
  use <- bool.guard(claimed.deleted, Ok(False))
  use withdrawn <- result.try(
    run(sql.withdrawn(transaction, claimed.id, source)),
  )
  use <- bool.guard(withdrawn.rows != [], Ok(False))
  use current <- result.try(current(transaction, claimed.id))
  use <- bool.guard(list.length(current) >= statement_limit, Ok(False))
  let next = merge.collected(current, Fact(text, source, False, topic, ""))
  case next == current {
    True -> run(sql.confirm(transaction, claimed.id)) |> result.replace(False)
    False ->
      add(transaction, claimed.id, "", title(claimed, wanted), next)
      |> result.replace(True)
  }
}

// A page emptied by erasure keeps only its digest and version counter. All
// other pages keep their title, including a person's changes to it.
fn title(claimed: sql.ClaimPageRow, wanted: Claim) -> String {
  case claimed.title {
    "" -> wanted.title
    current -> current
  }
}

pub fn save(
  database: pog.Connection,
  id: String,
  scopes: List(String),
  seen: Int,
  title: String,
  given: List(#(String, String)),
  person: String,
) -> Result(Nil, Stopped) {
  use transaction <- transaction(database)
  use locked <- result.try(lock(transaction, id, scopes))
  use <- bool.guard(locked.version != seen, Error(Overtaken))
  use current <- result.try(current(transaction, id))
  let #(next, withdrawn) = merge.by_person(current, given)
  case next == current && title == locked.title {
    True -> run(sql.confirm(transaction, id)) |> result.replace(Nil)
    False -> {
      use _ <- result.try(run(sql.withdraw(transaction, id, withdrawn)))
      add(transaction, id, person, title, next)
    }
  }
}

pub fn delete(
  database: pog.Connection,
  id: String,
  scopes: List(String),
) -> Result(Nil, Stopped) {
  use transaction <- transaction(database)
  use _ <- result.try(lock(transaction, id, scopes))
  run(sql.drop_content(transaction, id)) |> result.replace(Nil)
}

pub fn switch(
  database: pog.Connection,
  scope: String,
  enabled: Bool,
) -> Result(Nil, storage.Failure) {
  storage.write(database, sql.switch(_, scope, enabled))
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

fn claim(
  transaction: pog.Connection,
  wanted: Claim,
) -> Result(sql.ClaimPageRow, Stopped) {
  let kind = page.kind_to_string(wanted.kind)
  let inserted =
    sql.claim_page(
      transaction,
      wanted.id,
      wanted.scope,
      kind,
      wanted.agent,
      wanted.digest,
      wanted.title,
    )
  use inserted <- result.try(run(inserted))
  case inserted.rows {
    [row, ..] -> Ok(row)
    [] -> {
      let locked =
        sql.lock_subject(
          transaction,
          wanted.scope,
          kind,
          wanted.agent,
          wanted.digest,
        )
      use locked <- result.try(run(locked))
      use row <- result.map(
        list.first(locked.rows) |> result.replace_error(Missing),
      )
      sql.ClaimPageRow(row.id, row.title, row.version, row.deleted)
    }
  }
}

fn lock(
  transaction: pog.Connection,
  id: String,
  scopes: List(String),
) -> Result(sql.LockPageRow, Stopped) {
  use found <- result.try(run(sql.lock_page(transaction, id)))
  case found.rows {
    [row, ..] ->
      case !row.deleted && list.contains(scopes, row.scope) {
        True -> Ok(row)
        False -> Error(Missing)
      }
    [] -> Error(Missing)
  }
}

fn current(
  transaction: pog.Connection,
  id: String,
) -> Result(List(Fact), Stopped) {
  read.current(transaction, id) |> result.map_error(Broken)
}

fn add(
  transaction: pog.Connection,
  id: String,
  author: String,
  title: String,
  statements: List(Fact),
) -> Result(Nil, Stopped) {
  use added <- result.try(run(sql.add_version(transaction, id, author, title)))
  use version <- result.try(
    list.first(added.rows) |> result.replace_error(Missing),
  )
  run(sql.add_statements(
    transaction,
    id,
    version.number,
    list.map(statements, fn(one) { one.text }),
    list.map(statements, fn(one) { one.source }),
    list.map(statements, fn(one) { one.by_person }),
    list.map(statements, fn(one) { one.topic }),
  ))
  |> result.replace(Nil)
}

fn transaction(
  database: pog.Connection,
  work: fn(pog.Connection) -> Result(a, Stopped),
) -> Result(a, Stopped) {
  storage.transaction(database, on_failure: Broken, run: work)
}

fn run(done: Result(a, pog.QueryError)) -> Result(a, Stopped) {
  result.map_error(done, fn(error) { Broken(storage.failure(error)) })
}

pub fn withdrawals(
  database: pog.Connection,
) -> Result(List(#(String, String)), storage.Failure) {
  use found <- result.map(
    sql.all_withdrawn(database) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { #(row.page_id, row.source) })
}

pub fn withdraw_again(
  transaction: pog.Connection,
  id: String,
  source: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.withdraw_again(transaction, id, source)
    |> result.map_error(storage.failure),
  )
  list.any(found.rows, fn(row) { row.marked > 0 })
}
