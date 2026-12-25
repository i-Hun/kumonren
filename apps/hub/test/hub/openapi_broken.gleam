//// Hubs in which one dependency fails, for the statuses 500 and 503.

import audit
import envoy
import gleam/erlang/process
import gleam/list
import gleam/otp/actor
import gleam/result
import gleam/string
import hub/context.{type Context, Context}
import people
import pog
import rights
import sessions
import storage
import tasks
import usage

pub fn owner_fails(context: Context, refusal: rights.Refusal) -> Context {
  let conversations =
    context.Conversations(..context.conversations, owner: fn(_) {
      Error(refusal)
    })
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
  Context(..context, accept_message: fn(_, _, _, _) { Error(refusal) })
}

pub fn cost_fails(context: Context, failure: storage.Failure) -> Context {
  Context(..context, turn_cost: fn(_) { Error(failure) })
}

pub fn no_cost(context: Context) -> Context {
  Context(..context, turn_cost: fn(_) { Ok(usage.TurnCost(0, 0)) })
}

/// Every store that reads the pool of the hub meets a database that is not
/// there.
pub fn database_away(context: Context, run: fn(Context) -> a) -> a {
  let assert Ok(config) = away()
  database_at(context, config, run)
}

/// The same stores meet a database without their tables.
pub fn database_defect(context: Context, run: fn(Context) -> a) -> a {
  let assert Ok(config) = pool(without_tables())
  database_at(context, config, run)
}

fn pool(url: String) -> Result(pog.Config, storage.PoolError) {
  storage.pool(process.new_name("broken"), url, 1)
}

/// Nothing listens there, so a request need not wait two seconds in the queue.
fn away() -> Result(pog.Config, storage.PoolError) {
  pool("postgres://nobody@127.0.0.1:1/none")
  |> result.map(pog.queue_interval(_, 20))
}

fn database_at(
  context: Context,
  config: pog.Config,
  run: fn(Context) -> a,
) -> a {
  let assert Ok(started) = pog.start(config)
  let people = people.postgres(started.data)
  let answer = run(Context(..context, db: started.data, people:))
  process.send_exit(started.pid)
  answer
}

/// The boards are in a database that is not there.
pub fn boards_away(context: Context, run: fn(Context) -> a) -> a {
  let assert Ok(config) = away()
  boards_at(context, config, run)
}

/// The boards are in a database without their tables.
pub fn boards_defect(context: Context, run: fn(Context) -> a) -> a {
  let assert Ok(config) = pool(without_tables())
  boards_at(context, config, run)
}

fn boards_at(context: Context, config: pog.Config, run: fn(Context) -> a) -> a {
  let assert Ok(started) = pog.start(config)
  let store = tasks.postgres(started.data)
  let answer =
    run(Context(..context, tasks: store, board_store: fn(_) { store }))
  process.send_exit(started.pid)
  answer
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
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = process.new_name("journal")
  let pool = start(name, url)
  process.unlink(pool.pid)
  let owner = fn(session_id) {
    process.kill(pool.pid)
    replace(name, without_tables(), 100)
    context.conversations.owner(session_id)
  }
  let conversations = context.Conversations(..context.conversations, owner:)
  let journal = audit.postgres(pog.named_connection(name))
  run(Context(..context, journal:, conversations:))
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
