//// The curator of skills in the public API. A scope is the query
//// `scope`: `installation`, `personal/<person>`, `team/<name>` or `company`.
//// Its history is for who writes there, its settings and switches for who
//// publishes there; those of the installation for an administrator.

import gleam/dynamic/decode
import gleam/http.{type Method, Get, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context}
import hub/model_choice
import hub/model_setting
import hub/reply
import hub/skill_curator_rights as access
import hub/skill_curator_runs_api
import hub/skill_replies
import hub/skills
import people.{type Person}
import rights
import skill_curation.{type Overrides, Overrides}
import skill_curator
import wisp.{type Request, type Response}

pub type Operation =
  fn(Request, Context, Person, List(String)) -> Response

/// Each with its path below `/api/v1`.
pub fn operations() -> List(#(Method, List(String), Operation)) {
  let base = fn(path) { ["skill-curator", ..path] }
  list.append(
    [
      #(Get, base(["scopes"]), scopes),
      #(Get, base(["settings"]), read_settings),
      #(Put, base(["settings"]), write_settings),
    ],
    skill_curator_runs_api.operations(),
  )
}

fn scopes(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case skills.scopes(context, person.id, rights.Write) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(found) -> {
      let all = case access.may(context, person, rights.Publish, "company") {
        Ok(Nil) -> list.append(found, [access.installation])
        Error(_) -> found
      }
      let shown = fn(scope) {
        let managed = case scope {
          "installation" -> Ok(Nil)
          _ -> access.may(context, person, rights.Publish, scope)
        }
        json.object([
          #("scope", json.string(scope)),
          #("may_edit", json.bool(managed == Ok(Nil))),
        ])
      }
      reply.ok([#("scopes", json.array(all, shown))], 200)
    }
  }
}

fn read_settings(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use scope <- access.scoped(request, context, person, access.Read)
  settings_answer(context, person, scope)
}

fn settings_answer(
  context: Context,
  person: Person,
  scope: String,
) -> Response {
  let read = fn(owner) { skill_curator.settings(context.database, owner) }
  let found = {
    use defaults <- result.try(read(access.installation))
    use own <- result.map(case scope == access.installation {
      True -> Ok(defaults)
      False -> read(skill_curation.owner_of(scope))
    })
    #(defaults, own)
  }
  case found {
    Error(_) -> reply.problem("try_again", 503)
    Ok(#(defaults, own)) -> {
      let effective = case scope == access.installation {
        True -> skill_curation.effective(defaults, skill_curation.unset)
        False -> skill_curation.effective(defaults, own)
      }
      let managed = case scope {
        "installation" -> Ok(Nil)
        _ -> access.may(context, person, rights.Publish, scope)
      }
      let off = fn(value) {
        value == Some(False) && scope != access.installation
      }
      let switched_off =
        [
          #("curation", off(defaults.curation)),
          #("merging", off(defaults.merging)),
          #("rebuild", off(defaults.rebuild)),
        ]
        |> list.filter(fn(one) { one.1 })
        |> list.map(fn(one) { one.0 })
      reply.ok(
        [
          #("own", overrides_json(own)),
          #("effective", settings_json(effective)),
          #("switched_off", json.array(switched_off, json.string)),
          #(
            "models",
            json.array(
              model_setting.names(context.model, context.additional_models),
              json.string,
            ),
          ),
          #("may_edit", json.bool(managed == Ok(Nil))),
        ],
        200,
      )
    }
  }
}

fn settings_json(settings: skill_curation.Settings) -> Json {
  json.object([
    #("curation", json.bool(settings.curation)),
    #("merging", json.bool(settings.merging)),
    #("rebuild", json.bool(settings.rebuild)),
    #("limit_bytes", json.int(settings.limit_bytes)),
    #("target_bytes", json.int(settings.target_bytes)),
    #("every_hours", json.int(settings.every_hours)),
    #("stale_days", json.int(settings.stale_days)),
    #("archive_days", json.int(settings.archive_days)),
    #("model", json.string(settings.model)),
  ])
}

fn overrides_json(own: Overrides) -> Json {
  let switch = json.nullable(_, json.bool)
  let number = json.nullable(_, json.int)
  json.object([
    #("curation", switch(own.curation)),
    #("merging", switch(own.merging)),
    #("rebuild", switch(own.rebuild)),
    #("limit_bytes", number(own.limit_bytes)),
    #("target_bytes", number(own.target_bytes)),
    #("every_hours", number(own.every_hours)),
    #("stale_days", number(own.stale_days)),
    #("archive_days", number(own.archive_days)),
    #("model", json.nullable(own.model, json.string)),
  ])
}

/// The whole set of one owner; null unsets a field.
fn overrides_decoder() -> decode.Decoder(Overrides) {
  let field = fn(name, of, next) {
    decode.field(name, decode.optional(of), next)
  }
  let switch = fn(name, next) { field(name, decode.bool, next) }
  let number = fn(name, next) {
    decode.field(name, decode.optional(decode.int), next)
  }
  use curation <- switch("curation")
  use merging <- switch("merging")
  use rebuild <- switch("rebuild")
  use limit_bytes <- number("limit_bytes")
  use target_bytes <- number("target_bytes")
  use every_hours <- number("every_hours")
  use stale_days <- number("stale_days")
  use archive_days <- number("archive_days")
  use model <- decode.field("model", decode.optional(decode.string))
  decode.success(Overrides(
    curation:,
    merging:,
    rebuild:,
    limit_bytes:,
    target_bytes:,
    every_hours:,
    stale_days:,
    archive_days:,
    model:,
  ))
}

fn write_settings(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use scope <- access.scoped(request, context, person, access.Manage)
  use wanted <- skill_replies.body(request, overrides_decoder())
  let allowed = case wanted.model {
    Some("") | None -> True
    Some(name) -> option.is_some(model_choice.scoped(context, name))
  }
  let checked = case skill_curation.check(wanted), allowed {
    Ok(Nil), False -> Error(skill_curation.OutOfBounds("model"))
    found, True -> found
    Error(field), False -> Error(field)
  }
  case checked {
    Error(skill_curation.OutOfBounds(field)) -> skill_replies.invalid(field)
    Ok(Nil) -> {
      let owner = skill_curation.owner_of(scope)
      case
        skill_curator.save_settings(
          context.database,
          owner,
          wanted,
          by: person.id,
        )
      {
        Error(_) -> reply.problem("try_again", 503)
        Ok(Nil) -> {
          access.note(context, person, "skill_curator.settings_changed", scope)
          settings_answer(context, person, scope)
        }
      }
    }
  }
}
