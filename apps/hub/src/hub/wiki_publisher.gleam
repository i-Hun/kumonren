//// The supervisor retains only the timer and hub configuration. guard.run
//// starts a fresh monitored process for one link, then waits for it to exit.

import gleam/erlang/process.{type Subject}
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import hub/context.{type Context, Context}
import hub/guard
import hub/wiki_model
import hub/wiki_reach
import model_erasure
import rights
import storage
import wiki_sharing as sharing
import wisp

const every_ms = 5000

pub fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() {
    actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
      process.send_after(tick, every_ms, Nil)
      actor.initialised(tick) |> Ok
    })
    |> actor.on_message(fn(tick, _) {
      guard.run("team wiki extraction interrupted", fn() {
        case pass(context) {
          Ok(_) -> Nil
          Error(_) -> wisp.log_warning("team wiki extraction unavailable")
        }
      })
      process.send_after(tick, every_ms, Nil)
      actor.continue(tick)
    })
    |> actor.start
  })
}

/// A lease left by a crash or temporary failure expires. Its replacement
/// can replay the same paid answer, but cannot reuse the old lease.
pub fn pass(context: Context) -> Result(Int, storage.Failure) {
  use found <- result.try(sharing.claim(context.database))
  case found {
    None -> Ok(0)
    Some(job) -> {
      let authorize = fn(db, team) {
        wiki_reach.authorize(job.person, rights.Write, db, team)
      }
      use inputs <- result.try(sharing.inputs(context.database, job, authorize))
      case inputs {
        None -> Ok(0)
        Some(texts) -> extract(context, job, texts, authorize)
      }
    }
  }
}

fn extract(
  context: Context,
  job: sharing.Job,
  texts: List(String),
  authorize: sharing.Authorize,
) -> Result(Int, storage.Failure) {
  let db = context.database
  let active = sharing.active(_, job, authorize)
  let answers = model_erasure.while_present(db, context.answers, active)
  let reader = Context(..context, answers:)
  let origin = job.page <> "/" <> job.team
  case
    wiki_model.share(reader, job.person, origin, texts, job.guidance, active)
  {
    Ok(facts) -> sharing.finish(db, job, facts, authorize)
    Error(wiki_model.AdmissionLost) -> Ok(0)
    Error(wiki_model.Unavailable) -> Error(storage.Unavailable)
    // Team publication does not wait out an outage of the operator model.
    Error(wiki_model.Outage(_))
    | Error(wiki_model.Refused(_))
    | Error(wiki_model.SettledWithoutAnswer(_)) -> {
      wisp.log_warning("team wiki selection refused or missing")
      sharing.finish(db, job, [], authorize)
    }
  }
}
