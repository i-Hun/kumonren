//// Each wiki worker has its own timer. No collection holds up another.

import gleam/erlang/process.{type Subject}
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision
import gleam/result
import hub/context.{type Context}
import hub/guard
import hub/wiki_collector
import hub/wiki_mcp
import hub/wiki_publisher
import hub/wiki_reach
import people
import rights
import storage
import wiki_sources as sources
import wisp

const every_ms = 5000

pub fn add(tree: supervisor.Builder, context: Context) -> supervisor.Builder {
  tree
  |> supervisor.add(wiki_collector.supervised(context))
  |> supervisor.add(wiki_publisher.supervised(context))
  |> supervisor.add(supervised(context))
}

fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() {
    actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
      process.send_after(tick, every_ms, Nil)
      actor.initialised(tick) |> Ok
    })
    |> actor.on_message(fn(tick, _) {
      guard.run("wiki source sync interrupted", fn() {
        case pass(context) {
          Ok(_) -> Nil
          Error(_) -> wisp.log_warning("wiki source sync unavailable")
        }
      })
      process.send_after(tick, every_ms, Nil)
      actor.continue(tick)
    })
    |> actor.start
  })
}

/// Background authority belongs to the configuring lead, never the hub.
/// Recheck locked membership and switches before committing the response.
pub fn pass(context: Context) -> Result(Bool, storage.Failure) {
  let db = context.database
  use found <- result.try(sources.claim(db))
  case found {
    None -> Ok(False)
    Some(job) -> {
      let allowed =
        rights.check(rights.postgres(db), job.owner, rights.Publish, job.scope)
        == Ok(Nil)
        && context.may_start(job.owner) == Ok(people.MayStart)
        && wiki_reach.on(context, [job.scope]) == Ok([job.scope])
      let answer = case allowed {
        True -> wiki_mcp.changes(context, job)
        False -> Error(wiki_mcp.Unavailable)
      }
      sources.finish(db, job, answer, wiki_reach.authorize(
        job.owner,
        rights.Publish,
        _,
        job.scope,
      ))
    }
  }
}
