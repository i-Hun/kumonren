//// A person's autonomy in the public API. Only the person in their
//// own browser reads or changes it: an agent that holds a token or a key must
//// not widen what it may decide.

import audit
import autonomy_store.{type Refusal}
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/http.{type Method, Delete, Get, Put}
import gleam/http/request
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/autonomy
import hub/context.{type Context}
import hub/conversation_rule
import hub/delegation_settings
import hub/record
import hub/reply
import people.{type Person}
import person_autonomy.{
  type ConversationMode, type Level, type Value, AgentDecides, AskMe,
  Conversation,
}
import storage
import wisp.{type Request, type Response}

/// A word of a request that means nothing here.
type Unread {
  Unread
}

pub type Operation =
  fn(Request, Context, Person, List(String)) -> Response

/// Each with its path below `/api/v1`.
pub fn operations() -> List(#(Method, List(String), Operation)) {
  let session = ["sessions", "{name}", "autonomy"]
  list.map(
    [
      #(Get, ["autonomy"], read),
      #(Get, ["autonomy", "delegation"], delegation_settings.read),
      #(Put, ["autonomy", "delegation"], delegation_settings.put),
      #(Put, ["autonomy", "mode"], put_mode),
      #(Put, ["autonomy", "aspects", "{id}"], put_aspect),
      #(Delete, ["autonomy", "changes"], reset),
      #(Put, ["autonomy", "tools"], put_tool),
      #(Get, session, read_conversation),
      #(Put, session, put_conversation),
    ],
    fn(operation) { #(operation.0, operation.1, in_browser(operation.2)) },
  )
}

/// The route has let a person in. A request with a token is not their browser.
pub fn in_browser(run: Operation) -> Operation {
  fn(request, context, person, values) {
    case request.get_header(request, "authorization") {
      Ok(_) -> {
        // Only a good token or key gets this far, so each time counts.
        let entry =
          record.action(
            audit.Anonymous,
            None,
            "autonomy.refused",
            "api",
            audit.Denied,
          )
        record.keep(context, entry)
        reply.problem("browser_only", 403)
      }
      Error(Nil) -> run(request, context, person, values)
    }
  }
}

fn read(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case autonomy_store.settings(context.database, person: person.id) {
    Error(failure) -> failed(failure)
    Ok(settings) -> {
      let resets_mode = person_autonomy.has_mode_reset_overrides(settings)
      let resolved = person_autonomy.resolve(level(context), settings, None)
      let tools =
        dict.to_list(resolved.tools)
        |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
      reply.ok(
        [
          #("mode", json.string(person_autonomy.mode_word(settings.mode))),
          #(
            "changes",
            json.int(list.count(resolved.aspects, fn(one) { one.changed })),
          ),
          #("hasModeResetOverrides", json.bool(resets_mode)),
          #("aspects", json.array(resolved.aspects, setting_json)),
          #(
            "tools",
            json.array(tools, fn(tool) {
              json.object([
                #("tool", json.string(tool.0)),
                #("value", json.string(value_word(tool.1))),
              ])
            }),
          ),
        ],
        200,
      )
    }
  }
}

fn put_mode(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use word <- body(request, decode.at(["mode"], decode.string))
  person_autonomy.mode(word)
  |> result.replace_error(Unread)
  |> valid(fn(mode) {
    let entry = entry(person, "autonomy.mode_changed", "autonomy/mode")
    let chosen = audit.Code(person_autonomy.mode_word(mode))
    let entry =
      audit.Action(..entry, facts: dict.insert(entry.facts, "mode", chosen))
    change(context, person, None, entry, autonomy_store.choose_mode(
      _,
      person.id,
      mode,
    ))
  })
}

fn put_aspect(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use word <- body(
    request,
    decode.at(["value"], decode.optional(decode.string)),
  )
  let found = case values {
    [id] -> person_autonomy.aspect(id)
    _ -> Error(person_autonomy.UnknownAspect)
  }
  case found {
    Error(person_autonomy.UnknownAspect) -> reply.problem("unknown_aspect", 404)
    Ok(aspect) -> {
      use value <- valid(optional_value(word))
      let target = "autonomy/aspect/" <> person_autonomy.aspect_id(aspect)
      let entry = entry(person, "autonomy.aspect_changed", target)
      let write = case value {
        None -> autonomy_store.reset_aspect(_, person: person.id, aspect:)
        Some(value) -> autonomy_store.set_aspect(
          _,
          person: person.id,
          level: level(context),
          aspect:,
          value:,
        )
      }
      change(context, person, None, entry, write)
    }
  }
}

fn reset(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let entry = entry(person, "autonomy.changes_reset", "autonomy/changes")
  change(context, person, None, entry, autonomy_store.reset(_, person.id))
}

fn put_tool(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let wanted = {
    use tool <- decode.field("tool", decode.string)
    use word <- decode.field("value", decode.optional(decode.string))
    decode.success(#(tool, word))
  }
  use #(tool, word) <- body(request, wanted)
  optional_value(word)
  |> valid(fn(value) {
    // The name is the text of the person and stays out of the action log.
    let entry = entry(person, "autonomy.tool_rule_changed", "autonomy/tool")
    change(context, person, None, entry, autonomy_store.set_tool(
      _,
      person.id,
      tool,
      value,
    ))
  })
}

fn read_conversation(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use name <- only(values)
  use session_id <- access.read_conversation(context, person, None, name)
  use choices <- choices(context, person, session_id)
  case autonomy_store.conversation(context.database, session_id:) {
    Error(failure) -> failed(failure)
    Ok(found) -> reply.ok(conversation_rule.state_fields(found, choices), 200)
  }
}

fn put_conversation(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use name <- only(values)
  use session_id <- access.require_conversation(context, person, name)
  use word <- body(request, decode.at(["mode"], decode.optional(decode.string)))
  use choices <- choices(context, person, session_id)
  case word {
    None -> Ok(None)
    Some(word) ->
      conversation_rule.mode(word)
      |> result.map(Some)
      |> result.replace_error(Unread)
  }
  |> valid(fn(mode) {
    let has_effect = case mode {
      None -> True
      Some(mode) -> list.contains(choices, mode)
    }
    use <- bool.guard(!has_effect, reply.problem("no_effect", 409))
    let value = option.map(mode, Conversation(_, None))
    let target = record.session_target(person.id, session_id)
    let entry = entry(person, "autonomy.conversation_changed", target)
    change(
      context,
      person,
      Some(session_id),
      entry,
      autonomy_store.set_conversation(_, person: person.id, session_id:, value:),
    )
  })
}

/// The modes that have an effect here; `null` always has one.
fn choices(
  context: Context,
  person: Person,
  session_id: String,
  next: fn(List(ConversationMode)) -> Response,
) -> Response {
  let board = "person/" <> person.id
  case conversation_rule.choices(context.database, board, session_id) {
    Ok(found) -> next(found)
    Error(conversation_rule.Unread) -> reply.problem("try_again", 503)
  }
}

/// The name of a personal conversation of the person themselves.
fn only(values: List(String), next: fn(String) -> Response) -> Response {
  case values {
    [name] -> next(name)
    _ -> wisp.not_found()
  }
}

fn body(
  request: Request,
  decoder: decode.Decoder(value),
  next: fn(value) -> Response,
) -> Response {
  use body <- wisp.require_json(request)
  decode.run(body, decoder)
  |> result.replace_error(Unread)
  |> valid(next)
}

fn valid(
  found: Result(value, Unread),
  next: fn(value) -> Response,
) -> Response {
  case found {
    Ok(value) -> next(value)
    Error(Unread) -> reply.problem("invalid_body", 422)
  }
}

fn entry(person: Person, name: String, target: String) -> audit.Action {
  record.action(audit.Person(person.id), None, name, target, audit.Done)
}

/// The change and its entry in the action log are written together, with the
/// time of it: older words in a chat no longer count. `session_id` is
/// the conversation, or `None` for the settings.
fn change(
  context: Context,
  person: Person,
  session_id: Option(String),
  entry: audit.Action,
  write: fn(_) -> Result(Nil, Refusal),
) -> Response {
  let written = {
    use transaction <- storage.transaction(
      context.database,
      autonomy_store.NotStored,
    )
    // First, so that every writer locks the person before anything else.
    use Nil <- result.try(
      autonomy_store.changed_in_web(transaction, person: person.id, session_id:)
      |> result.map_error(autonomy_store.NotStored),
    )
    use Nil <- result.try(write(transaction))
    audit.record_action(transaction, entry)
    |> result.map_error(autonomy_store.NotStored)
  }
  case written {
    Ok(Nil) -> wisp.response(204)
    Error(autonomy_store.Locked) -> reply.problem("locked", 409)
    Error(autonomy_store.InvalidTool) -> reply.problem("invalid_tool", 422)
    Error(autonomy_store.TooManyTools) -> reply.problem("too_many_tools", 409)
    Error(autonomy_store.QuoteTooLong) -> reply.problem("text_too_long", 422)
    Error(autonomy_store.NotText) -> reply.problem("null_character", 422)
    Error(autonomy_store.NotStored(failure)) -> failed(failure)
  }
}

fn failed(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(detail) | storage.Defect(detail) ->
      reply.defect("autonomy: " <> detail)
  }
}

/// The ceiling of the installation for the choices of a person.
pub fn level(context: Context) -> Level {
  autonomy.ceiling(context.autonomy)
}

fn value_word(value: Value) -> String {
  case value {
    AskMe -> "ask"
    AgentDecides -> "agent"
  }
}

fn optional_value(word: Option(String)) -> Result(Option(Value), Unread) {
  case word {
    None -> Ok(None)
    Some(word) -> value_of(word) |> result.map(Some)
  }
}

fn value_of(word: String) -> Result(Value, Unread) {
  case word {
    "ask" -> Ok(AskMe)
    "agent" -> Ok(AgentDecides)
    _ -> Error(Unread)
  }
}

fn setting_json(setting: person_autonomy.Setting) -> Json {
  let group = case person_autonomy.group(setting.aspect) {
    person_autonomy.Cards -> "cards"
    person_autonomy.Outside -> "outside"
    person_autonomy.Conversations -> "conversations"
    person_autonomy.Learning -> "learning"
  }
  let locked = case setting.locked {
    True -> Some("Set by your company")
    False -> None
  }
  json.object([
    #("id", json.string(person_autonomy.aspect_id(setting.aspect))),
    #("group", json.string(group)),
    #("value", json.string(value_word(setting.value))),
    #("changed", json.bool(setting.changed)),
    #("locked", json.nullable(locked, json.string)),
  ])
}
