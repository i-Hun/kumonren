//// The providers of models in the web UI, for an administrator of the company.
//// A key goes in and never comes out.

import audit
import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/mcp_servers_api
import hub/model_setting
import hub/provider_form.{type Wanted, Wanted}
import hub/record
import hub/reply
import hub/setup/api as setup_api
import hub/setup/flow
import hub/web_providers
import model_probe
import model_providers.{type Stored}
import models
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

type Operation =
  fn(Request, Context, Person, List(String)) -> Response

/// Each with its path below `/api/v1`.
pub fn operations() -> List(#(Method, List(String), Operation)) {
  let one = ["model-providers", "{name}"]
  [
    #(Get, ["model-providers"], index),
    #(Put, one, save),
    #(Delete, one, remove),
    #(Post, ["model-providers", "{name}", "check"], check),
  ]
}

/// More would make the list of models unusable.
const models_limit = 50

type Stop {
  Refused(mcp_servers_api.Stop)
  /// Somebody else added, changed or removed it meanwhile.
  Changed
  Unknown
  Invalid(field: String)
  NotServed(web_providers.NotServed)
  Store(storage.Failure)
}

fn allowed(
  context: Context,
  person: Person,
  action: String,
) -> Result(Nil, Stop) {
  mcp_servers_api.allow(context, person, action, fn(store, person) {
    rights.require_administrator(store, person:)
  })
  |> result.map_error(Refused)
}

fn all(context: Context) -> Result(List(Stored), Stop) {
  model_providers.all(context.database) |> result.map_error(Store)
}

fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let answer = {
    use Nil <- result.try(allowed(context, person, "model.provider"))
    use stored <- result.map(all(context))
    let configured =
      model_setting.names(context.model, context.additional_models)
      |> list.filter(fn(name) {
        !list.any(stored, fn(one) { list.contains(routes(one), name) })
      })
    reply.ok(
      [
        #("gateway", json.bool(web_providers.gateway(context) != None)),
        #("vault", json.bool(web_providers.vault(context) != None)),
        #("configured", json.array(configured, json.string)),
        #("providers", json.array(stored, shown(context, _))),
      ],
      200,
    )
  }
  either(answer)
}

fn routes(stored: Stored) -> List(String) {
  list.map(stored.models, fn(model) {
    model_providers.route_name(stored.name, model.name)
  })
}

fn shown(context: Context, stored: Stored) -> Json {
  let #(state, field) = case built(context, stored, None) {
    Ok(_) -> #("ready", None)
    Error(web_providers.KeyClosed) -> #("key_closed", None)
    Error(web_providers.NoGateway) -> #("no_gateway", None)
    Error(web_providers.Unusable(field:)) -> #("invalid", Some(field))
  }
  let settings = stored.settings
  json.object([
    #("name", json.string(stored.name)),
    #("kind", json.string(model_providers.kind_name(settings.kind))),
    #("address", json.string(settings.address)),
    #("region", json.string(settings.region)),
    #("project", json.string(settings.project)),
    #(
      "role",
      json.nullable(model_providers.role(settings.sign_in), json.string),
    ),
    #("models", json.array(stored.models, shown_model(stored.name, _))),
    #("revision", json.int(stored.revision)),
    #("state", json.string(state)),
    #("field", json.nullable(field, json.string)),
  ])
}

fn shown_model(provider: String, model: model_providers.Model) -> Json {
  let value = fn(setting: #(String, String, String)) {
    list.key_find(model.settings, setting.0) |> result.unwrap(setting.2)
  }
  json.object(
    list.flatten([
      [
        #("name", json.string(model.name)),
        #(
          "shown_as",
          json.string(model_providers.route_name(provider, model.name)),
        ),
      ],
      list.map(web_providers.numbers, fn(setting) {
        let number = int.parse(value(setting)) |> option.from_result
        #(setting.0, json.nullable(number, json.int))
      }),
      list.map(web_providers.words, fn(setting) {
        #(setting.0, json.string(value(setting)))
      }),
    ]),
  )
}

fn save(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let name = string.concat(values)
  use wanted <- body(request, provider_form.decoder())
  let answer = {
    use Nil <- result.try(allowed(context, person, "model.provider.changed"))
    use #(stored, key) <- result.try(candidate(context, name, wanted))
    use _ <- result.try(
      built(context, stored, Some(key)) |> result.map_error(NotServed),
    )
    use stored <- result.try(sealed(context, stored, wanted))
    let action = case wanted.revision {
      None -> "model.provider.added"
      Some(_) -> "model.provider.changed"
    }
    let saved = {
      use transaction <- storage.transaction(context.database, Store)
      use saved <- result.try(
        model_providers.save(transaction, stored, revision: wanted.revision)
        |> result.map_error(Store),
      )
      use revision <- result.try(option.to_result(saved, Changed))
      noted(person, action, stored)
      |> audit.record_action(transaction, _)
      |> result.replace(revision)
      |> result.map_error(Store)
    }
    use revision <- result.map(saved)
    reply.ok([#("revision", json.int(revision))], 200)
  }
  either(answer)
}

fn sealed(
  context: Context,
  stored: Stored,
  wanted: Wanted,
) -> Result(Stored, Stop) {
  case wanted.key, model_providers.role(wanted.settings.sign_in) {
    Some(key), None ->
      web_providers.vault(context)
      |> option.to_result(web_providers.KeyClosed)
      |> result.try(web_providers.seal(_, stored, key))
      |> result.map_error(NotServed)
    _, _ -> Ok(stored)
  }
}

fn remove(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let name = string.concat(values)
  let answer = {
    use Nil <- result.try(allowed(context, person, "model.provider.removed"))
    use stored <- result.try(all(context))
    use stored <- result.try(
      list.find(stored, fn(one) { one.name == name })
      |> result.replace_error(Unknown),
    )
    use transaction <- storage.transaction(context.database, Store)
    use found <- result.try(
      model_providers.remove(transaction, name) |> result.map_error(Store),
    )
    use <- bool.guard(!found, Error(Unknown))
    noted(person, "model.provider.removed", stored)
    |> audit.record_action(transaction, _)
    |> result.replace(wisp.response(204))
    |> result.map_error(Store)
  }
  either(answer)
}

/// Which provider and of what kind; never its address or key.
fn noted(person: Person, action: String, stored: Stored) -> audit.Action {
  let kind = model_providers.kind_name(stored.settings.kind)
  let sign_in = case model_providers.role(stored.settings.sign_in) {
    None -> "key"
    Some(_) -> "role"
  }
  audit.Action(
    ..record.action(
      audit.Person(person.id),
      None,
      action,
      "model-provider/" <> stored.name,
      audit.Done,
    ),
    facts: dict.from_list([
      #("kind", audit.Code(kind)),
      #("sign_in", audit.Code(sign_in)),
    ]),
  )
}

/// Asks one model of the provider as it stands in the form. Nothing is stored,
/// reserved or counted.
fn check(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let name = string.concat(values)
  use wanted <- body(request, provider_form.decoder())
  let answer = {
    use Nil <- result.try(allowed(context, person, "model.provider.checked"))
    use #(stored, key) <- result.try(candidate(context, name, wanted))
    use found <- result.try(
      built(context, stored, Some(key)) |> result.map_error(NotServed),
    )
    use model <- result.try(
      list.first(found) |> result.replace_error(Invalid("models")),
    )
    // Recorded before the request leaves for the address that was typed.
    use Nil <- result.map(
      noted(person, "model.provider.checked", stored)
      |> audit.record_action(context.database, _)
      |> result.map_error(Store),
    )
    model_probe.ask(
      model.provider,
      model.model,
      max_output_tokens: models.max_output_tokens(model.route),
    )
    |> result.map_error(flow.CheckFailed)
    |> setup_api.checked
  }
  either(answer)
}

fn built(
  context: Context,
  stored: Stored,
  key: Option(String),
) -> Result(List(model_setting.Model), web_providers.NotServed) {
  use key <- result.try(case key {
    Some(key) -> Ok(key)
    None -> web_providers.key(context, stored)
  })
  web_providers.models(context, stored, key)
}

/// The provider as it would be stored, with the key to use. A stored key never
/// goes to a new address.
fn candidate(
  context: Context,
  name: String,
  wanted: Wanted,
) -> Result(#(Stored, String), Stop) {
  let Wanted(settings:, key:, models:, revision:) = wanted
  let names = list.map(models, fn(model) { model.name })
  use <- bool.guard(!model_providers.is_name(name), Error(Invalid("name")))
  use <- bool.guard(
    names == []
      || list.contains(names, "")
      || list.length(names) > models_limit
      || list.unique(names) != names,
    Error(Invalid("models")),
  )
  use Nil <- result.try(
    model_providers.check(settings)
    |> result.map_error(fn(invalid) { Invalid(invalid.field) }),
  )
  let to = fn(sealed_key) {
    let revision = option.unwrap(revision, 0)
    model_providers.stored(name, settings, sealed_key, models, revision)
  }
  case model_providers.role(settings.sign_in), key {
    Some(_), Some(_) -> Error(Invalid("key"))
    Some(_), None -> Ok(#(to(<<>>), ""))
    None, Some(key) -> Ok(#(to(<<>>), key))
    None, None -> {
      use stored <- result.try(all(context))
      use kept <- result.try(
        list.find(stored, fn(one) {
          one.name == name
          && Some(one.revision) == revision
          && one.sealed_key != <<>>
          && model_providers.same_place(one.settings, settings)
        })
        |> result.replace_error(Invalid("key")),
      )
      use key <- result.map(
        web_providers.key(context, kept) |> result.map_error(NotServed),
      )
      #(to(kept.sealed_key), key)
    }
  }
}

fn body(
  request: Request,
  decoder: Decoder(value),
  next: fn(value) -> Response,
) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decoder) {
    Ok(value) -> next(value)
    Error(_) -> reply.problem("invalid_body", 422)
  }
}

fn either(answer: Result(Response, Stop)) -> Response {
  case answer {
    Ok(response) -> response
    Error(Refused(stop)) -> mcp_servers_api.refuse(stop)
    Error(Changed) -> reply.problem("provider_changed", 409)
    Error(Unknown) -> reply.problem("unknown_provider", 404)
    Error(Invalid(field:)) | Error(NotServed(web_providers.Unusable(field:))) ->
      reply.ok(
        [#("error", json.string("invalid")), #("field", json.string(field))],
        422,
      )
    Error(NotServed(web_providers.NoGateway)) ->
      reply.problem("no_model_gateway", 409)
    Error(NotServed(web_providers.KeyClosed)) ->
      reply.problem("key_closed", 409)
    Error(Store(storage.Unavailable)) -> reply.problem("try_again", 503)
    Error(Store(storage.Constraint(detail)))
    | Error(Store(storage.Defect(detail))) ->
      reply.defect("model providers: " <> detail)
  }
}
