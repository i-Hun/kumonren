//// The runs of the curator, what it archived and the skills it leaves alone,
//// in the public API. `hub/skill_curator_api` has the settings.

import gleam/dynamic/decode
import gleam/http.{type Method, Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp.{type Timestamp}
import hub/context.{type Context}
import hub/curator/owner
import hub/curator/retire
import hub/curator/undo
import hub/read_scope
import hub/reply
import hub/skill_creation_undo
import hub/skill_curator as curator
import hub/skill_curator_rights as access
import hub/skill_replies
import people.{type Person}
import rights
import skill_curation
import skill_curator
import wisp.{type Request, type Response}

/// Runs of one list.
const run_limit = 50

pub type Operation =
  fn(Request, Context, Person, List(String)) -> Response

pub fn operations() -> List(#(Method, List(String), Operation)) {
  let base = fn(path) { ["skill-curator", ..path] }
  [
    #(Get, base(["runs"]), runs),
    #(Post, base(["runs"]), run_now),
    #(Get, base(["runs", "{id}"]), one_run),
    #(Post, base(["runs", "{id}", "undo"]), undo_run),
    #(Get, base(["skills"]), skill_states),
    #(Get, base(["archive"]), archive),
    #(Post, base(["archive", "{name}", "restore"]), restore),
    #(
      Put,
      ["skills", "{name}", "history", "archive-creation"],
      skill_creation_undo.put,
    ),
    #(Put, base(["skills", "{name}", "excluded"]), exclude),
  ]
}

fn runs(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use scope <- access.scoped(request, context, person, access.Read)
  case skill_curator.runs(context.database, [scope], run_limit) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(found) ->
      reply.ok([#("runs", json.array(found, run_json))], 200)
      |> read_scope.of(scope)
  }
}

fn run_now(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use scope <- access.scoped(request, context, person, access.Manage)
  // The access.installation has no skills of its own.
  case scope == access.installation {
    True -> skill_replies.invalid("scope")
    False ->
      case curator.run_now(context, scope) {
        Ok(Nil) -> reply.ok([#("queued", json.bool(True))], 202)
        Error(_) -> reply.problem("try_again", 503)
      }
  }
}

/// A run that the person may not see looks like one that does not exist.
fn found_run(
  context: Context,
  person: Person,
  values: List(String),
  access: access.Access,
  next: fn(skill_curator.Run) -> Response,
) -> Response {
  case values {
    [id] ->
      case skill_curator.run(context.database, id) {
        Error(_) -> reply.problem("try_again", 503)
        Ok(None) -> reply.problem("unknown_run", 404)
        Ok(Some(run)) ->
          case access.may(context, person, rights.Write, run.scope) {
            Error(_) -> reply.problem("unknown_run", 404)
            Ok(Nil) ->
              access.require(context, person, run.scope, access, fn() {
                next(run)
              })
          }
      }
    _ -> wisp.not_found()
  }
}

fn one_run(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use run <- found_run(context, person, values, access.Read)
  reply.ok([#("run", run_json(run))], 200) |> read_scope.of(run.scope)
}

fn undo_run(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use run <- found_run(context, person, values, access.Manage)
  case undo.run(context, run, person.id) {
    Ok(Nil) -> {
      access.note(context, person, "skill_curator.run_undone", run.scope)
      wisp.response(204)
    }
    Error(undo.NotDone) -> reply.problem("not_undoable", 409)
    Error(undo.Edited(skill)) ->
      reply.ok(
        [
          #("error", json.string("edited_since")),
          #("skill", json.string(skill)),
        ],
        409,
      )
    Error(undo.Unavailable(detail)) -> {
      wisp.log_warning("skill curator: undo failed: " <> detail)
      reply.problem("try_again", 503)
    }
  }
}

fn skill_states(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use scope <- access.scoped(request, context, person, access.Read)
  let found = {
    use ages <- result.try(
      retire.ages(context, scope, timestamp.system_time())
      |> result.map_error(owner.failure_to_string),
    )
    use excluded <- result.map(
      skill_curator.excluded(context.database, [scope])
      |> result.map_error(string.inspect),
    )
    let used =
      list.map(ages, fn(one) { #({ one.0 }.name, one.1 != retire.Fresh, False) })
    list.append(used, list.map(excluded, fn(one) { #(one.1, False, True) }))
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  }
  case found {
    Error(_) -> reply.problem("try_again", 503)
    Ok(found) ->
      reply.ok(
        [
          #(
            "skills",
            json.array(found, fn(one) {
              json.object([
                #("name", json.string(one.0)),
                #("stale", json.bool(one.1)),
                #("excluded", json.bool(one.2)),
              ])
            }),
          ),
          #(
            "may_edit",
            json.bool(
              access.may(context, person, rights.Publish, scope) == Ok(Nil),
            ),
          ),
        ],
        200,
      )
  }
}

fn archive(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use scope <- access.scoped(request, context, person, access.Read)
  case skill_curator.archived(context.database, [scope]) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(found) ->
      reply.ok(
        [
          #(
            "skills",
            json.array(found, fn(one) {
              json.object([
                #("name", json.string(one.name)),
                #("archived_at", time_json(one.at)),
              ])
            }),
          ),
        ],
        200,
      )
  }
}

fn restore(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use scope <- access.scoped(request, context, person, access.Manage)
  case values {
    [name] -> {
      let restored = {
        use changed <- result.try(skill_curator.archive(
          context.database,
          scope,
          name,
          archived: False,
          run: None,
          by: person.id,
        ))
        // A skill that just came back is not old.
        use Nil <- result.map(case changed {
          True -> skill_curator.used(context.database, scope, name)
          False -> Ok(Nil)
        })
        changed
      }
      case restored {
        Error(_) -> reply.problem("try_again", 503)
        Ok(False) -> reply.problem("unknown_skill", 404)
        Ok(True) -> {
          access.note(context, person, "skill_curator.skill_restored", scope)
          wisp.response(204)
        }
      }
    }
    _ -> wisp.not_found()
  }
}

fn exclude(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use scope <- access.scoped(request, context, person, access.Manage)
  use excluded <- skill_replies.body(
    request,
    decode.at(["excluded"], decode.bool),
  )
  case values {
    [name] ->
      case
        skill_curator.exclude(
          context.database,
          scope,
          name,
          excluded,
          by: person.id,
        )
      {
        Error(_) -> reply.problem("try_again", 503)
        Ok(Nil) -> {
          access.note(context, person, "skill_curator.exclusion_changed", scope)
          wisp.response(204)
        }
      }
    _ -> wisp.not_found()
  }
}

fn time_json(at: Timestamp) -> Json {
  json.string(timestamp.to_rfc3339(at, calendar.utc_offset))
}

fn run_json(run: skill_curator.Run) -> Json {
  json.object([
    #("id", json.string(run.id)),
    #("scope", json.string(run.scope)),
    #("kind", json.string(run.kind)),
    #("skills", json.array(run.skills, json.string)),
    #("state", json.string(run.state)),
    #("report", skill_curation.report_json(run.report)),
    #("changes", skill_curation.changes_json(run.changes)),
    #("model", json.string(run.model)),
    #("started_at", time_json(run.started_at)),
  ])
}
