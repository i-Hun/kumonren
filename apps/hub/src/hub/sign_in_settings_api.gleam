//// How a company signs in, in the web UI: the providers beside the one of the
//// environment, and what the hub takes from the company directory. Only an
//// administrator sees or changes it. A client secret goes in and never comes
//// out; a key of the directory is shown once.

import directory_settings
import gleam/bool
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/calendar
import gleam/time/timestamp
import hub/company
import hub/context.{type Context}
import hub/directory_settings_api
import hub/reply
import hub/sign_in_answer.{type Stop, Store}
import hub/sign_in_provider_api
import hub/sign_in_ways
import hub/stored_directory
import hub/stored_providers
import people.{type Person}
import sign_in_providers.{type Stored}
import wisp.{type Request, type Response}

type Operation =
  fn(Request, Context, Person, List(String)) -> Response

/// Each with its path below `/api/v1`.
pub fn operations() -> List(#(Method, List(String), Operation)) {
  let provider = ["sign-in-providers", "{name}"]
  [
    #(Get, ["sign-in-settings"], index),
    #(Put, provider, sign_in_provider_api.save),
    #(Delete, provider, sign_in_provider_api.remove),
    #(Put, ["directory-settings"], directory_settings_api.save),
    #(Post, ["directory-keys"], directory_settings_api.add_key),
    #(Delete, ["directory-keys", "{id}"], directory_settings_api.remove_key),
  ]
}

fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let get = context.installation.setting
  sign_in_answer.either({
    use first <- result.try(sign_in_answer.allowed(
      context,
      person,
      "sign_in.settings",
    ))
    use stored <- result.try(
      sign_in_providers.all(context.database) |> result.map_error(Store),
    )
    use directory <- result.map(directory(context))
    let issuer = sign_in_providers.issuer(first)
    reply.ok(
      [
        #("issuer", json.string(issuer)),
        #("callback", json.nullable(callback(context), json.string)),
        #("vault", json.bool(result.is_ok(stored_providers.vault(get)))),
        #("providers", json.array(stored, shown(context, issuer, _))),
        #("directory", directory),
      ],
      200,
    )
  })
}

/// Where each provider has to send the browser back.
fn callback(context: Context) -> Option(String) {
  case company.read(context.installation.setting) {
    Ok(Some(company)) -> Some(company.settings.redirect_uri)
    Ok(None) | Error(_) -> None
  }
}

fn shown(context: Context, first: String, stored: Stored) -> Json {
  let #(state, field) = {
    // The environment names it too, and that one counts.
    use <- bool.guard(stored.issuer == first, #("in_environment", None))
    case stored_providers.opened(context.installation.setting, stored) {
      Ok(_) -> #("ready", None)
      Error(stored_providers.KeyClosed) -> #("key_closed", None)
      Error(stored_providers.Unusable(field:)) -> #("invalid", Some(field))
    }
  }
  json.object([
    #("name", json.string(stored.name)),
    #("label", json.string(stored.label)),
    #("issuer", json.string(stored.issuer)),
    #("client_id", json.string(stored.client_id)),
    #("scopes", json.string(stored.scopes)),
    #("params", json.string(stored.params)),
    #("required_claim", json.string(stored.required_claim)),
    #("admits_everybody", json.bool(stored.admits_everybody)),
    #("enabled", json.bool(stored.enabled)),
    #("revision", json.int(stored.revision)),
    #("state", json.string(state)),
    #("field", json.nullable(field, json.string)),
  ])
}

fn directory(context: Context) -> Result(Json, Stop) {
  use now <- result.try(
    sign_in_ways.directory(context) |> result.map_error(Store),
  )
  use stored <- result.try(
    directory_settings.read(context.database) |> result.map_error(Store),
  )
  use keys <- result.map(
    directory_settings.keys(context.database) |> result.map_error(Store),
  )
  let configured = case context.scim {
    Some(scim) -> list.length(scim.keys)
    None -> 0
  }
  let settings = case now {
    Some(scim) -> stored_directory.settings(scim, 0)
    None -> directory_settings.settings("sub", [], [], 0)
  }
  json.object([
    #("on", json.bool(option.is_some(now))),
    #("claim", json.string(settings.claim)),
    #("role_groups", json.array(settings.role_groups, json.string)),
    #("allowed_groups", json.array(settings.allowed_groups, json.string)),
    // None while the settings are those of the environment.
    #(
      "revision",
      json.nullable(stored, fn(settings) { json.int(settings.revision) }),
    ),
    #("configured_keys", json.int(configured)),
    #(
      "keys",
      json.array(keys, fn(key) {
        json.object([
          #("id", json.string(key.id)),
          #(
            "created_at",
            json.string(timestamp.to_rfc3339(
              key.created_at,
              calendar.utc_offset,
            )),
          ),
        ])
      }),
    ),
  ])
}
