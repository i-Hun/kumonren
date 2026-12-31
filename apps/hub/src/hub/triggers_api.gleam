//// A person's trigger definitions. Only that person can see or manage them.

import audit
import gleam/bool
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp
import hub/access
import hub/context.{type Context}
import hub/key_answers
import hub/keys_api
import hub/read_scope
import hub/record
import hub/reply
import hub/run_delivery
import hub/team_scope
import hub/thread_destination
import hub/trigger_body
import hub/trigger_loop
import mattermost
import people.{type Person}
import rights
import storage
import trigger_events
import triggers
import wisp.{type Request, type Response}

pub fn index(
  request: Request,
  context: Context,
  person: Person,
  _: List(String),
) -> Response {
  case wisp.get_query(request) |> list.key_find("team") {
    Ok(team) -> {
      use scope <- team_scope.require(context, person, team)
      listed(context, person, Some(team)) |> read_scope.of(scope)
    }
    Error(Nil) -> listed(context, person, None)
  }
}

fn listed(context: Context, person: Person, team: Option(String)) -> Response {
  let answer = {
    use away <- result.try(keys_api.works_while_away(context, person))
    use found <- result.map(
      case team {
        None -> triggers.of_person(context.database, person.id)
        Some(team) -> triggers.of_team(context.database, person.id, team)
      }
      |> result.map_error(key_answers.not_stored),
    )
    reply.ok(
      [
        #("works_while_away", json.bool(away)),
        #("triggers", json.array(found, trigger_body.view)),
      ],
      200,
    )
  }
  key_answers.either(answer)
}

pub fn create(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- key_answers.body(request, trigger_body.decoder())
  let trigger_body.Body(
    name:,
    prompt:,
    team:,
    conversation:,
    script:,
    at:,
    cron:,
    zone:,
    event:,
    report:,
    destination:,
  ) = body
  let report = triggers.report_named(report)
  case
    trigger_body.plan(at, cron, zone, event),
    report,
    event,
    context.event_secret
  {
    Error(trigger_body.NoPlan(code)), _, _, _ -> reply.problem(code, 422)
    Ok(_), Error(_), _, _ -> reply.problem("invalid_report", 422)
    Ok(_), _, Some(_), None -> reply.problem("events_off", 409)
    Ok(plan), Ok(report), _, _ -> {
      let draft =
        triggers.draft(team, name, prompt, conversation, plan, script, report)
        |> triggers.posting(destination)
      let made = {
        use Nil <- result.try(case destination {
          None -> may_report(context, person, report)
          // A thread needs no direct chat of the person.
          Some(_) -> Ok(Nil)
        })
        use Nil <- result.try(has_sandbox(context, script))
        use Nil <- result.try(may_use(context, person, team))
        use Nil <- result.try(case destination {
          None -> Ok(Nil)
          Some(id) -> may_post(context, person, team, conversation, report, id:)
        })
        use Nil <- result.try(is_there(context, person, team, conversation))
        let #(now, _) =
          timestamp.system_time()
          |> timestamp.to_unix_seconds_and_nanoseconds
        use id <- result.map(
          triggers.create(context.database, person_id: person.id, draft:, now:)
          |> result.map_error(not_created),
        )
        log(context, person, id, "trigger.create")
        reply.ok(made_view(context, id, plan), 200)
      }
      key_answers.either(made)
    }
  }
}

/// For events, only creation returns the secret and destination.
fn made_view(
  context: Context,
  id: String,
  plan: triggers.Plan,
) -> List(#(String, Json)) {
  let of_events = case triggers.checked_by(plan), context.event_secret {
    Some(_), Some(master) -> [
      #("path", json.string("/hooks/" <> id)),
      #("secret", json.string(trigger_events.secret(master, id))),
    ]
    _, _ -> []
  }
  [#("id", json.string(id)), ..of_events]
}

fn may_use(
  context: Context,
  person: Person,
  team: Option(String),
) -> Result(Nil, Response) {
  case team {
    None -> Ok(Nil)
    Some(team) -> {
      use Nil <- result.try(
        context.conversations.may_use(person.id, "team/" <> team)
        |> result.map_error(missing(_, "unknown_team")),
      )
      use <- bool.guard(
        access.sandbox(context) == None,
        Error(reply.problem("no_sandbox", 409)),
      )
      Ok(Nil)
    }
  }
}

fn may_report(
  context: Context,
  person: Person,
  report: triggers.Report,
) -> Result(Nil, Response) {
  run_delivery.ready(context, person.id, report)
  |> result.map_error(fn(reason) {
    case reason {
      run_delivery.NotReady(code) -> reply.problem(code, 409)
      run_delivery.NotRead -> reply.problem("try_again", 503)
    }
  })
}

fn may_post(
  context: Context,
  person: Person,
  team: Option(String),
  conversation: Option(String),
  report: triggers.Report,
  id id: String,
) -> Result(Nil, Response) {
  case team, conversation, report == triggers.kept {
    Some(team), None, False ->
      case
        thread_destination.allowed(context, person_id: person.id, team:, id:)
      {
        Ok(Some(destination)) ->
          case
            list.any(context.chats, fn(bot) {
              mattermost.conversation(bot.api.surface) == destination.surface
            })
          {
            True -> Ok(Nil)
            False -> Error(reply.problem("no_chat", 409))
          }
        Ok(None) -> Error(reply.problem("destination_denied", 409))
        Error(_) -> Error(reply.problem("try_again", 503))
      }
    _, _, _ -> Error(reply.problem("invalid_destination", 422))
  }
}

fn has_sandbox(
  context: Context,
  script: Option(String),
) -> Result(Nil, Response) {
  case script, access.sandbox(context) {
    Some(_), None -> Error(reply.problem("no_sandbox", 409))
    Some(_), Some(_) | None, Some(_) | None, None -> Ok(Nil)
  }
}

fn is_there(
  context: Context,
  person: Person,
  team: Option(String),
  conversation: Option(String),
) -> Result(Nil, Response) {
  case conversation {
    None -> Ok(Nil)
    Some(name) ->
      trigger_loop.heard_in(context, person.id, team, name)
      |> result.replace(Nil)
      |> result.map_error(missing(_, "unknown_session"))
  }
}

fn missing(refusal: rights.Refusal, code: String) -> Response {
  case refusal {
    rights.TryAgain -> reply.problem("try_again", 503)
    rights.NotFound | rights.Denied | rights.Invalid(..) ->
      reply.problem(code, 404)
    rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.Failed(..) -> reply.defect("trigger: " <> code)
  }
}

fn not_created(reason: triggers.NotCreated) -> Response {
  case reason {
    triggers.TooMany -> reply.problem("too_many_triggers", 409)
    triggers.NotStored(failure) -> key_answers.not_stored(failure)
    triggers.Invalid(invalid) -> reply.problem(triggers.code(invalid), 422)
  }
}

pub fn remove(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use id <- keys_api.only(values)
  triggers.remove(context.database, person_id: person.id, id:)
  |> done(context, person, id, "trigger.remove")
}

pub fn pause(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use id <- keys_api.only(values)
  use #(paused, definition_version) <- key_answers.body(
    request,
    trigger_body.pause_decoder(),
  )
  case paused {
    True ->
      triggers.pause(context.database, person_id: person.id, id:)
      |> done(context, person, id, "trigger.pause")
    False -> {
      let #(now, _) =
        timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
      case
        triggers.resume_definition(
          context.database,
          person_id: person.id,
          id:,
          definition_version:,
          now:,
        )
      {
        Ok(Nil) -> done(Ok(True), context, person, id, "trigger.resume")
        Error(triggers.Unknown) -> unknown()
        Error(triggers.DefinitionChanged) ->
          reply.problem("trigger_definition_changed", 409)
        Error(triggers.NothingToStart) -> reply.problem("never_starts", 409)
        Error(triggers.NotWritten(failure)) -> key_answers.not_stored(failure)
      }
    }
  }
}

fn done(
  outcome: Result(Bool, storage.Failure),
  context: Context,
  person: Person,
  id: String,
  name: String,
) -> Response {
  case outcome {
    Ok(True) -> {
      log(context, person, id, name)
      wisp.no_content()
    }
    Ok(False) -> unknown()
    Error(failure) -> key_answers.not_stored(failure)
  }
}

fn unknown() -> Response {
  reply.problem("unknown_trigger", 404)
}

fn log(context: Context, person: Person, id: String, name: String) -> Nil {
  record.keep(
    context,
    record.action(
      audit.Person(person.id),
      None,
      name,
      "trigger/" <> id,
      audit.Allowed,
    ),
  )
}
