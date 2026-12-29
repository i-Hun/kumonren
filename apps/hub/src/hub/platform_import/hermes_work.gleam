//// What of a profile of Hermes tells the agent how and when to work: `SOUL.md`
//// becomes the person's instructions, and each scheduled job a paused trigger.
//// Nothing that is here is changed, and no work starts until the person lets a
//// trigger go on.

import audit
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/platform_import/hermes_jobs.{type Job, type Planned}
import hub/platform_import/hermes_profile as profile
import hub/platform_import/part.{type Part, type Stopped, Part, Stopped}
import hub/platform_import/report.{type Fate, LeftOut, Moved, Present}
import hub/record
import instructions
import pog
import triggers

const persona = "SOUL.md"

/// `found` is `SOUL.md`.
pub fn instructions_of(
  transaction: pog.Connection,
  person_id: String,
  found: profile.Soul,
) -> Result(Part, Stopped) {
  let done = fn(fate, notes) {
    Ok(Part([part.entry(report.Instructions, persona, fate)], notes))
  }
  use <- bool.guard(
    found == profile.NotText,
    done(LeftOut("it is not text"), []),
  )
  let text = case found {
    profile.Soul(text) -> text
    profile.NotText -> ""
  }
  let soul = string.trim(text)
  case soul, profile.starter_soul(text) {
    "", _ -> done(LeftOut("it is empty"), [])
    _, True -> done(LeftOut("it is the text that Hermes starts with"), [])
    _, False -> {
      use versions <- result.try(
        instructions.recent(transaction, person: person_id)
        |> result.map_error(fn(failure) {
          Stopped("instructions: " <> string.inspect(failure))
        }),
      )
      case versions {
        [current, ..] if current.text == soul -> done(Present, [])
        [_, ..] ->
          done(LeftOut("the person has written instructions of their own"), [])
        [] ->
          case
            instructions.write(
              transaction,
              person: person_id,
              text: soul,
              seen: 0,
            )
          {
            Ok(Nil) ->
              done(Moved, [
                "`SOUL.md` is now on the page `Your instructions`: read it there, it was written for Hermes",
              ])
            Error(instructions.TooLong) ->
              done(
                LeftOut(
                  "it is longer than the instructions of a person may be: shorten it on the page `Your instructions`",
                ),
                [],
              )
            Error(instructions.NotText) ->
              done(LeftOut("it holds a character that cannot be stored"), [])
            Error(instructions.Changed as refusal)
            | Error(instructions.Unavailable as refusal)
            | Error(instructions.Failed(..) as refusal) ->
              Error(Stopped("instructions: " <> string.inspect(refusal)))
          }
      }
    }
  }
}

/// The jobs as triggers of the person. `source` keeps their ids apart from
/// those of another person, so a later export adds only what is new.
pub fn schedules(
  transaction: pog.Connection,
  person_id: String,
  source source: String,
  jobs jobs: List(Job),
) -> Result(Part, Stopped) {
  use here <- result.try(
    triggers.of_person(transaction, person_id)
    |> result.map_error(broken),
  )
  let here = list.map(here, fn(trigger) { trigger.id })
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  use parts <- result.map(
    list.try_map(part.once(jobs, fn(job) { job.id }), fn(record) {
      let #(job, repeated) = record
      let entry = fn(fate, notes) {
        Part([part.entry(report.Schedules, job.name, fate)], notes)
      }
      let id = part.key(source, ["job", job.id])
      use <- bool.guard(repeated, Ok(entry(LeftOut(part.twice), [])))
      use <- bool.guard(list.contains(here, id), Ok(entry(Present, [])))
      case job.planned {
        Error(hermes_jobs.Skipped(reason)) -> Ok(entry(LeftOut(reason), []))
        Ok(planned) -> {
          use fate <- result.map(add(
            transaction,
            person_id,
            id,
            job,
            planned,
            now,
          ))
          let notes = case fate {
            Moved ->
              list.map(planned.notes, fn(note) {
                "scheduled job " <> part.quoted(job.name) <> ": " <> note
              })
            Present | LeftOut(_) -> []
          }
          entry(fate, notes)
        }
      }
    }),
  )
  let done = part.join(parts)
  let added = list.any(done.entries, fn(entry) { entry.fate == Moved })
  case added {
    False -> done
    True ->
      Part(..done, notes: [
        "imported jobs are paused: check each on the page `Schedules`, then let it go on",
        ..done.notes
      ])
  }
}

/// Makes the trigger and pauses it, both in the transaction of the import.
fn add(
  transaction: pog.Connection,
  person_id: String,
  id: String,
  job: Job,
  planned: Planned,
  now: Int,
) -> Result(Fate, Stopped) {
  let draft =
    triggers.draft(
      None,
      job.name,
      planned.prompt,
      None,
      planned.plan,
      None,
      planned.report,
    )
  case triggers.create_as(transaction, id:, person_id:, draft:, now:) {
    Error(triggers.Invalid(invalid)) -> Ok(LeftOut(why(invalid)))
    Error(triggers.TooMany) ->
      Ok(LeftOut("the person has as many schedules as one may have"))
    Error(triggers.NotStored(failure)) -> Error(broken(failure))
    Ok(_) -> {
      use paused <- result.try(
        triggers.pause(transaction, person_id:, id:)
        |> result.map_error(broken),
      )
      case paused {
        // The person removed the trigger of an earlier import.
        False -> Ok(Present)
        True -> {
          use Nil <- result.map(
            audit.record_action(
              transaction,
              record.action(
                audit.Installation,
                Some(person_id),
                "trigger.create",
                "trigger/" <> id,
                audit.Allowed,
              ),
            )
            |> result.map_error(broken),
          )
          Moved
        }
      }
    }
  }
}

fn why(invalid: triggers.Invalid) -> String {
  case triggers.code(invalid) {
    "never_starts" -> "its time has passed"
    "invalid_expression" -> "its expression is not read here"
    "unknown_zone" -> "its time zone is not known here"
    "invalid_prompt" -> "its prompt is too long or holds what cannot be stored"
    code -> "a schedule here refuses it: " <> code
  }
}

fn broken(failure: a) -> Stopped {
  Stopped("schedules: " <> string.inspect(failure))
}
