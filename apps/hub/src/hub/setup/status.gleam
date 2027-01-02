//// What the team setup wizard did not do. This read runs no checks and does
//// not read credentials or editable settings.

import gleam/http.{type Method, Get}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context.{type Context}
import hub/person_answers
import hub/reply
import hub/setup/verification
import hub/unread_settings
import people.{type Person}
import rights
import wisp.{type Request, type Response}

type Operation =
  fn(Request, Context, Person, List(String)) -> Response

pub fn operations() -> List(#(Method, List(String), Operation)) {
  [#(Get, ["setup", "status"], read)]
}

pub fn available(context: Context) -> Bool {
  option.is_some(marker(context))
}

fn marker(context: Context) -> Option(String) {
  case context.company {
    // Presence distinguishes a guided deployment from an existing one, even
    // when the wizard had nothing to skip.
    Some(_) -> context.installation.setting("KUMONREN_TEAM_SETUP")
    None -> None
  }
}

fn read(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case marker(context) {
    None -> reply.problem("not_available", 404)
    Some(marked) -> {
      case
        person_answers.is_administrator(
          rights.postgres(context.database),
          person.id,
        )
      {
        Ok(True) ->
          case verification.checked(request, context) {
            Ok(checked) -> show(marked, checked)
            Error(verification.InvalidProof) ->
              reply.problem("invalid_setup_verification", 403)
          }
        Ok(False) -> reply.problem("forbidden", 403)
        Error(refusal) -> person_answers.refused(refusal)
      }
    }
  }
}

fn show(marked: String, checked: Bool) -> Response {
  let found = string.split(marked, ",") |> list.map(string.trim)
  let skipped = list.filter(["chat", "public_address"], list.contains(found, _))
  let not_checked = case checked {
    True -> []
    False -> ["sign_in"]
  }
  reply.ok(
    [
      #("skipped", json.array(skipped, json.string)),
      #("not_checked", json.array(not_checked, json.string)),
      unread_settings.field(),
    ],
    200,
  )
}
