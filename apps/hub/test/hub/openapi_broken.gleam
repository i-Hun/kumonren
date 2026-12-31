//// Hubs in which one dependency fails, for the statuses 500 and 503.

import audit
import envoy
import gleam/erlang/process
import gleam/list
import gleam/otp/actor
import gleam/string
import hub/context.{type Context, Context}
import models
import people
import pog
import rights
import sessions
import storage
import tasks

pub fn owner_fails(context: Context, refusal: rights.Refusal) -> Context {
  let conversations =
    context.Conversations(
      ..context.conversations,
      owner: fn(_) { Error(refusal) },
      right: fn(_) { Error(refusal) },
    )
  Context(..context, conversations:)
}

/// The right of a member of a team cannot be asked for.
pub fn member_check_fails(
  context: Context,
  refusal: rights.Refusal,
) -> Context {
  let conversations =
    context.Conversations(..context.conversations, may_use: fn(_, _) {
      Error(refusal)
    })
  Context(..context, conversations:)
}

/// Whose the conversations are cannot be read.
pub fn owners_fail(context: Context, failure: storage.Failure) -> Context {
  let conversations =
    context.Conversations(..context.conversations, of_all: fn() {
      Error(failure)
    })
  Context(..context, conversations:)
}

/// A change of a conversation cannot be recorded.
pub fn change_fails(context: Context, failure: storage.Failure) -> Context {
  let conversations =
    context.Conversations(..context.conversations, record_change: fn(_, _) {
      Error(failure)
    })
  Context(..context, conversations:)
}

pub fn accept_fails(context: Context, refusal: sessions.Refusal) -> Context {
  Context(
    ..context,
    accept_message: fn(_, _, _, _) { Error(refusal) },
    accept_with_choice: fn(_, _, _, _, _) { Error(refusal) },
  )
}

pub fn cost_fails(context: Context, failure: storage.Failure) -> Context {
  Context(..context, turn_costs: fn(_) { Error(failure) })
}

pub fn no_cost(context: Context) -> Context {
  Context(..context, turn_costs: fn(_) { Ok([]) })
}

/// Every store that reads the pool of the hub meets a database that is not
/// there.
pub fn database_away(context: Context, run: fn(Context) -> a) -> a {
  database_at(context, away_pool(), run)
}

/// The same stores meet a database without their tables.
pub fn database_defect(context: Context, run: fn(Context) -> a) -> a {
  database_at(context, defect_pool(), run)
}

fn database_at(
  context: Context,
  started: actor.Started(pog.Connection),
  run: fn(Context) -> a,
) -> a {
  let people = people.postgres(started.data)
  let answer = run(Context(..context, database: started.data, people:))
  process.send_exit(started.pid)
  answer
}

/// Only the saved answers are in a database that is not there.
pub fn answers_away(context: Context, run: fn(Context) -> a) -> a {
  answers_at(context, away_pool(), run)
}

/// Only the saved answers are in a database without their tables.
pub fn answers_defect(context: Context, run: fn(Context) -> a) -> a {
  answers_at(context, defect_pool(), run)
}

fn answers_at(
  context: Context,
  started: actor.Started(pog.Connection),
  run: fn(Context) -> a,
) -> a {
  let answer = run(Context(..context, answers: models.postgres(started.data)))
  process.send_exit(started.pid)
  answer
}

/// The boards are in a database that is not there.
pub fn boards_away(context: Context, run: fn(Context) -> a) -> a {
  boards_at(context, away_pool(), run)
}

/// The boards are in a database without their tables.
pub fn boards_defect(context: Context, run: fn(Context) -> a) -> a {
  boards_at(context, defect_pool(), run)
}

fn boards_at(
  context: Context,
  started: actor.Started(pog.Connection),
  run: fn(Context) -> a,
) -> a {
  let store = tasks.postgres(started.data)
  let answer =
    run(Context(..context, tasks: store, board_store: fn(_) { store }))
  process.send_exit(started.pid)
  answer
}

const nowhere = "postgres://nobody@127.0.0.1:1/none"

/// It refuses soon: a real pool lets a caller wait for seconds, and these calls
/// are many. `packages/storage` tests that wait.
fn away_pool() -> actor.Started(pog.Connection) {
  let assert Ok(config) = storage.pool(process.new_name("broken"), nowhere, 1)
  let assert Ok(started) =
    config
    |> pog.queue_target(50)
    |> pog.queue_interval(50)
    |> pog.start
  started
}

/// It is there, so a caller waits for its connection as usual: a refusal would
/// hide the defect.
fn defect_pool() -> actor.Started(pog.Connection) {
  start(process.new_name("broken"), without_tables())
}

/// A database of the same server that has none of our tables.
fn without_tables() -> String {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert [_, ..rest] = list.reverse(string.split(url, "/"))
  string.join(list.reverse(rest), "/") <> "/template1"
}

/// The journal answers the question of the right, and then its tables are gone:
/// only the read of the stream meets the defect. The hub asks for the owner
/// between the two, so the pool behind the journal is replaced there.
pub fn journal_defect(context: Context, run: fn(Context) -> a) -> a {
  let #(database, lose_tables, stop) =
    losing_tables("journal", without_tables())
  let right = fn(session_id) {
    lose_tables()
    context.conversations.right(session_id)
  }
  let conversations = context.Conversations(..context.conversations, right:)
  let journal = audit.postgres(database)
  let answer = run(Context(..context, journal:, conversations:))
  stop()
  answer
}

/// The database of the hub, without its tables once `run` calls the function.
pub fn database_defect_later(
  context: Context,
  run: fn(Context, fn() -> Nil) -> a,
) -> a {
  lost_later(context, without_tables(), run)
}

/// The database of the hub, which is not there once `run` calls the function.
pub fn database_away_later(
  context: Context,
  run: fn(Context, fn() -> Nil) -> a,
) -> a {
  lost_later(context, nowhere, run)
}

fn lost_later(
  context: Context,
  url: String,
  run: fn(Context, fn() -> Nil) -> a,
) -> a {
  let #(database, lose, stop) = losing_tables("later", url)
  let answer = run(Context(..context, database:), lose)
  stop()
  answer
}

/// A pool of its own, a function that takes its tables away and one that ends it.
fn losing_tables(
  prefix: String,
  next: String,
) -> #(pog.Connection, fn() -> Nil, fn() -> Nil) {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = process.new_name(prefix)
  let pool = start(name, url)
  process.unlink(pool.pid)
  let lose_tables = fn() {
    process.kill(pool.pid)
    replace(name, next, 100)
  }
  let stop = fn() {
    case process.named(name) {
      Ok(pid) -> {
        // The pool that replaced the first one is linked to who asked for it.
        process.unlink(pid)
        process.kill(pid)
      }
      Error(Nil) -> Nil
    }
  }
  #(pog.named_connection(name), lose_tables, stop)
}

fn start(
  name: process.Name(pog.Message),
  url: String,
) -> actor.Started(pog.Connection) {
  let assert Ok(config) = storage.pool(name, url, 1)
  let assert Ok(started) = pog.start(config)
  started
}

/// The name of a killed pool is free only a moment later.
fn replace(name: process.Name(pog.Message), url: String, tries: Int) -> Nil {
  case process.named(name) {
    Error(Nil) -> {
      start(name, url)
      Nil
    }
    Ok(_) -> {
      assert tries > 0
      process.sleep(10)
      replace(name, url, tries - 1)
    }
  }
}
