//// The agents and model names a person may choose, never provider settings.

import gleam/json
import gleam/list
import gleam/option
import gleam/string
import hub/autonomy
import hub/context.{type Context}
import hub/model_profile
import hub/model_setting
import hub/reply
import mattermost
import people.{type Person}
import rights
import wisp.{type Request, type Response}

/// Everybody has a personal agent, so only the teams are listed.
pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let store = rights.postgres(context.database)
  case rights.scopes(store, person: person.id, action: rights.Use) {
    Ok(scopes) -> {
      let teams =
        list.filter_map(scopes, fn(scope) {
          case string.split_once(scope, "team/") {
            Ok(#("", team)) -> Ok(team)
            Ok(_) | Error(Nil) -> Error(Nil)
          }
        })
      reply.ok(
        [
          #("model", json.string(context.model)),
          #(
            "models",
            json.array(
              model_setting.names(context.model, context.additional_models),
              json.string,
            ),
          ),
          #("profile", json.string(model_profile.name(context.model_profile))),
          #("teams", json.array(teams, json.string)),
          #("autonomy", json.string(autonomy.text(context.autonomy))),
          #("mattermost", json.bool(context.chats != [])),
          #("company_sign_in", json.bool(option.is_some(context.company))),
          ..chat_name(context)
        ],
        200,
      )
    }
    Error(refusal) ->
      case refusal {
        rights.TryAgain -> reply.problem("try_again", 503)
        rights.NotFound
        | rights.Invalid(_)
        | rights.Denied
        | rights.TeamExists
        | rights.RoleChanged
        | rights.LastAdministrator
        | rights.AdministratorExists
        | rights.Failed(_) -> reply.defect("teams: " <> string.inspect(refusal))
      }
  }
}

/// The names of the chats whose accounts a person can link, absent without a bot.
fn chat_name(context: Context) -> List(#(String, json.Json)) {
  case context.chats {
    [] -> []
    chats -> {
      let names =
        list.map(chats, fn(bot) { mattermost.surface_name(bot.api.surface) })
      [#("chat", json.string(string.join(names, ", ")))]
    }
  }
}
