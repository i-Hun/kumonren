//// Hubs in which one dependency fails, for the statuses 500 and 503.

import envoy
import gleam/erlang/process
import gleam/list
import gleam/string
import hub/context.{type Context, Context}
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

pub fn accept_fails(context: Context, refusal: sessions.Refusal) -> Context {
  Context(..context, accept_message: fn(_, _, _, _) { Error(refusal) })
}

pub fn cost_fails(context: Context, failure: storage.Failure) -> Context {
  Context(..context, turn_cost: fn(_) { Error(failure) })
}

pub fn no_cost(context: Context) -> Context {
  Context(..context, turn_cost: fn(_) { Ok(usage.TurnCost(0, 0)) })
}

/// The boards are in a database that is not there.
pub fn boards_away(context: Context, run: fn(Context) -> a) -> a {
  boards_at(context, "postgres://nobody@127.0.0.1:1/none", run)
}

/// The boards are in a database without their tables.
pub fn boards_defect(context: Context, run: fn(Context) -> a) -> a {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert [_, ..rest] = list.reverse(string.split(url, "/"))
  let server = string.join(list.reverse(rest), "/")
  boards_at(context, server <> "/template1", run)
}

fn boards_at(context: Context, url: String, run: fn(Context) -> a) -> a {
  let assert Ok(config) = storage.pool(process.new_name("broken"), url, 1)
  let assert Ok(started) = pog.start(config)
  let answer = run(Context(..context, tasks: tasks.postgres(started.data)))
  process.send_exit(started.pid)
  answer
}
