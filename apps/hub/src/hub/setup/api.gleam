//// The routes of the settings of a personal installation. A terminal and the
//// web UI use them alike. A secret is only ever said to be set.

import audit
import gleam/dynamic/decode.{type Decoder}
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/collector
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/setup/chat_view
import hub/setup/draft
import hub/setup/environment
import hub/setup/flow.{type Setup}
import hub/setup/langfuse
import hub/setup/media_settings
import hub/setup_vault
import installation
import model_probe
import people.{type Person}
import wisp.{type Request, type Response}

type Operation =
  fn(Request, Context, Person, List(String)) -> Response

/// Each with its path below `/api/v1`.
pub fn operations() -> List(#(Method, List(String), Operation)) {
  [
    #(Get, ["setup"], read),
    #(Post, ["setup", "check"], check),
    #(Put, ["setup", "model"], put_model),
    #(Put, ["setup", "chat"], put_chat),
    #(Put, ["setup", "media"], put_media),
    #(Put, ["setup", "langfuse"], put_langfuse),
    #(Delete, ["setup", "langfuse"], delete_langfuse),
  ]
}

/// Only the local user of an installation with setup and a valid vault can use it.
pub fn seals_for(
  context: Context,
  person: Person,
) -> Option(installation.Seals) {
  let get = context.installation.setting
  case person.id == people.local_user.id && environment.enabled(get) {
    True -> setup_vault.seals(get) |> option.from_result
    False -> None
  }
}

fn with_setup(
  context: Context,
  person: Person,
  next: fn(Setup) -> Response,
) -> Response {
  case seals_for(context, person) {
    Some(seals) -> next(context.installation.setup(context.database, seals))
    None -> reply.problem("not_available", 404)
  }
}

fn read(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use setup <- with_setup(context, person)
  show(setup)
}

/// What `GET /setup` answers.
fn show(setup: Setup) -> Response {
  case flow.read(setup) {
    Error(failure) -> refuse(failure)
    Ok(#(stored, get)) -> {
      let text = fn(name) { option.unwrap(get(name), "") }
      let numbers =
        list.map(draft.numbers, fn(number) {
          let #(field, name, default) = number
          let value = int.parse(text(name)) |> option.from_result
          #(field, json.nullable(option.or(value, default), json.int))
        })
      let model = [
        #("url", json.string(text("KUMONREN_MODEL_URL"))),
        #("model", json.string(text("KUMONREN_MODEL"))),
        #("profile", json.string(text("KUMONREN_MODEL_PROFILE"))),
        ..numbers
      ]
      reply.ok(
        [
          #("connected", json.bool(flow.connected(stored, get))),
          #("revision", json.int(stored.revision)),
          #("live", json.bool(stored.applied >= stored.revision)),
          #("unreadable", json.array(stored.closed, json.string)),
          #("model", json.object(model)),
          #("key_set", json.bool(text("KUMONREN_MODEL_KEY") != "")),
          #(
            "budget_limit_micro",
            environment.ceiling(setup.environment, environment.budget_name)
              |> json.nullable(json.int),
          ),
          #(
            "media_urls",
            json.array(media_settings.endpoints(setup.environment), json.string),
          ),
          #("speech", media_settings.state(get, media_settings.Speech)),
          #(
            "transcription",
            media_settings.state(get, media_settings.Transcription),
          ),
          ..chat_view.fields(text)
        ],
        200,
      )
    }
  }
}

fn check(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use setup <- with_setup(context, person)
  use body <- wisp.require_json(request)
  case decode.run(body, model_decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) -> checked(flow.check(setup, wanted))
  }
}

/// A model that does not answer is a result of a check, not an error of it.
pub fn checked(outcome: Result(Nil, flow.Failure)) -> Response {
  case outcome {
    Ok(Nil) -> reply.ok([#("ok", json.bool(True))], 200)
    Error(flow.CheckFailed(failure)) ->
      reply.ok([#("ok", json.bool(False)), ..described(failure)], 200)
    Error(flow.NotNow as failure)
    | Error(flow.Invalid(_) as failure)
    | Error(flow.Changed as failure) -> refuse(failure)
  }
}

fn put_model(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use setup <- with_setup(context, person)
  use body <- wisp.require_json(request)
  case decode.run(body, model_decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) ->
      stored(
        context,
        person,
        "setup.model",
        flow.save_model(setup, wanted),
        setup.restart,
      )
  }
}

fn put_chat(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use setup <- with_setup(context, person)
  use body <- wisp.require_json(request)
  case decode.run(body, chat_decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) ->
      stored(
        context,
        person,
        "setup.chat",
        flow.save_chat(setup, wanted),
        setup.restart,
      )
  }
}

fn put_media(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use setup <- with_setup(context, person)
  use body <- wisp.require_json(request)
  case decode.run(body, media_settings.decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) -> {
      let saved = flow.save_media(setup, wanted)
      stored(context, person, "setup.media", saved, setup.restart)
    }
  }
}

fn put_langfuse(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use setup <- with_setup(context, person)
  use body <- wisp.require_json(request)
  let decoder = {
    use url <- decode.field("url", decode.string)
    use public_key <- decode.field("public_key", decode.string)
    use secret_key <- decode.field("secret_key", decode.string)
    decode.success(langfuse.Draft(url:, public_key:, secret_key:))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(draft) ->
      case langfuse.save(setup, draft) {
        Ok(#(revision, trace_id)) ->
          accepted(context, person, "setup.langfuse", setup.restart, [
            #("revision", json.int(revision)),
            #("trace_id", json.string(trace_id)),
          ])
        Error(failure) -> langfuse_refused(failure)
      }
  }
}

fn delete_langfuse(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use setup <- with_setup(context, person)
  case langfuse.disable(setup) {
    Ok(revision) ->
      accepted(context, person, "setup.langfuse.disable", setup.restart, [
        #("revision", json.int(revision)),
      ])
    Error(failure) -> langfuse_refused(failure)
  }
}

fn langfuse_refused(failure: langfuse.Failure) -> Response {
  case failure {
    langfuse.Invalid(name) -> invalid_setting(name)
    langfuse.DestinationConflict -> reply.problem("destination_conflict", 422)
    langfuse.SetupChanged -> reply.problem("setup_changed", 409)
    langfuse.NotNow -> reply.problem("try_again", 503)
    langfuse.CheckFailed(collector.NoAnswer) ->
      reply.problem("langfuse_unreachable", 422)
    langfuse.CheckFailed(collector.PartialRejection) ->
      reply.problem("langfuse_partial_rejection", 422)
    langfuse.CheckFailed(collector.InvalidAcknowledgement) ->
      reply.problem("langfuse_invalid_acknowledgement", 422)
    langfuse.CheckFailed(collector.Refused(status:)) -> {
      let error = #("error", json.string("langfuse_refused"))
      reply.ok([error, #("status", json.int(status))], 422)
    }
  }
}

fn stored(
  context: Context,
  person: Person,
  action: String,
  outcome: Result(Int, flow.Failure),
  restart: fn() -> Nil,
) -> Response {
  case outcome {
    Ok(revision) ->
      accepted(context, person, action, restart, [
        #("revision", json.int(revision)),
      ])
    Error(failure) -> refuse(failure)
  }
}

/// The action log gets the fact of a change and no value.
fn accepted(
  context: Context,
  person: Person,
  action: String,
  restart: fn() -> Nil,
  fields: List(#(String, json.Json)),
) -> Response {
  record.keep(
    context,
    record.action(
      audit.Person(person.id),
      None,
      action,
      "installation",
      audit.Done,
    ),
  )
  restart()
  reply.ok(fields, 202)
}

fn invalid_setting(name: String) -> Response {
  reply.ok(
    [#("error", json.string("invalid")), #("field", json.string(name))],
    422,
  )
}

fn refuse(failure: flow.Failure) -> Response {
  case failure {
    flow.NotNow -> reply.problem("try_again", 503)
    flow.Invalid(name) -> invalid_setting(name)
    flow.Changed -> reply.problem("setup_changed", 409)
    flow.CheckFailed(failure) ->
      reply.ok(
        [#("error", json.string("check_failed")), ..described(failure)],
        422,
      )
  }
}

fn described(failure: model_probe.Failure) -> List(#(String, json.Json)) {
  let #(category, detail) = case failure {
    model_probe.Unreachable -> #("unreachable", None)
    model_probe.Unauthorized -> #("unauthorized", None)
    model_probe.ModelNotFound -> #("model_not_found", None)
    model_probe.TimedOut -> #("timeout", None)
    model_probe.BadAnswer(detail) -> #("bad_answer", option.Some(detail))
  }
  let detail = case detail {
    option.Some(detail) -> [#("detail", json.string(detail))]
    None -> []
  }
  [#("category", json.string(category)), ..detail]
}

fn model_decoder() -> Decoder(draft.Model) {
  use url <- decode.field("url", decode.string)
  use model <- decode.field("model", decode.string)
  use key <- optional("key", decode.string)
  use profile <- optional("profile", decode.string)
  use numbers <- decode.then(
    list.fold(draft.numbers, decode.success([]), fn(found, number) {
      use so_far <- decode.then(found)
      use value <- decode.optional_field(
        number.0,
        so_far,
        decode.optional(decode.int)
          |> decode.map(fn(value) { [#(number.0, value), ..so_far] }),
      )
      decode.success(value)
    }),
  )
  decode.success(draft.Model(url:, model:, key:, profile:, numbers:))
}

fn chat_decoder() -> Decoder(draft.Chat) {
  use kind <- decode.field("kind", decode.string)
  use url <- decode.optional_field("url", "", decode.string)
  use token <- optional("token", decode.string)
  use app_token <- optional("app_token", decode.string)
  use bot_token <- optional("bot_token", decode.string)
  use off <- decode.optional_field("off", False, decode.bool)
  use keep_others <- decode.optional_field("keep_others", False, decode.bool)
  // Without `keep_others` a chat takes the place of the others, as before.
  let chosen = fn(chat) {
    case keep_others {
      True -> decode.success(chat)
      False -> decode.success(draft.Alone(chat))
    }
  }
  case kind {
    "none" -> decode.success(draft.AllOff)
    "mattermost" if off ->
      decode.success(draft.Off(installation.mattermost_names))
    "slack" if off -> decode.success(draft.Off(installation.slack_names))
    "telegram" if off -> decode.success(draft.Off(installation.telegram_names))
    "mattermost" -> chosen(draft.Mattermost(url:, token:))
    "slack" -> chosen(draft.Slack(app_token:, bot_token:))
    "telegram" -> chosen(draft.Telegram(token:))
    _ -> decode.failure(draft.AllOff, "ChatKind")
  }
}

fn optional(
  name: String,
  of: Decoder(value),
  next: fn(Option(value)) -> Decoder(end),
) -> Decoder(end) {
  decode.optional_field(name, None, decode.map(of, option.Some), next)
}
