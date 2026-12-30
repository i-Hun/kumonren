//// The settings of the installation, through the API of the hub.

import cli/api
import cli/hub.{type Hub}
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

/// What is connected now.
pub type State {
  State(
    connected: Bool,
    revision: Int,
    live: Bool,
    url: String,
    model: String,
    /// The kinds of the chats that are set.
    chats: List(String),
  )
}

pub type Candidate {
  Candidate(
    url: String,
    model: String,
    key: Option(String),
    numbers: List(#(String, Int)),
  )
}

/// What the hub says of settings.
pub type Said(value) {
  Done(value)
  /// The model gave no good answer.
  NoAnswer(category: String, detail: String)
  /// This setting is wrong. Its value is not told.
  Wrong(setting: String)
}

/// A check asks the model, which may take as long as its own time limit.
const check_ms = 200_000

const restart_tries = 90

pub fn read(hub: Hub) -> Result(State, hub.Failure) {
  use body <- result.try(hub.call(hub, api.Setup, "", []))
  hub.read(body, state(), "the settings")
}

pub fn check(hub: Hub, candidate: Candidate) -> Result(Said(Nil), hub.Failure) {
  asked(hub, api.CheckModel, model_body(candidate), checked())
}

/// The number of the stored settings. The hub restarts to serve them.
pub fn save_model(
  hub: Hub,
  candidate: Candidate,
) -> Result(Said(Int), hub.Failure) {
  asked(hub, api.SaveModel, model_body(candidate), stored())
}

pub fn save_chat(
  hub: Hub,
  fields: List(#(String, String)),
) -> Result(Said(Int), hub.Failure) {
  let given = list.map(fields, fn(field) { #(field.0, json.string(field.1)) })
  // The wizard adds or changes a chat; `none` turns them all off all the same.
  let body =
    [#("keep_others", json.bool(True)), ..given]
    |> json.object
    |> json.to_string
  asked(hub, api.SaveChat, body, stored())
}

pub fn save_langfuse(
  hub: Hub,
  url: String,
  public_key: String,
  secret_key: String,
) -> Result(#(Int, String), hub.Failure) {
  let body =
    json.object([
      #("url", json.string(url)),
      #("public_key", json.string(public_key)),
      #("secret_key", json.string(secret_key)),
    ])
    |> json.to_string
  use response <- result.try(hub.call(hub, api.SaveLangfuse, body, []))
  hub.read(response, langfuse_stored(), "the Langfuse settings")
}

pub fn disable_langfuse(hub: Hub) -> Result(Int, hub.Failure) {
  use response <- result.try(hub.call(hub, api.DisableLangfuse, "", []))
  hub.read(response, revision(), "the Langfuse settings")
}

fn revision() -> Decoder(Int) {
  use revision <- decode.field("revision", decode.int)
  decode.success(revision)
}

fn langfuse_stored() -> Decoder(#(Int, String)) {
  use revision <- decode.field("revision", decode.int)
  use trace_id <- decode.field("trace_id", decode.string)
  case bit_array.base16_decode(trace_id) {
    Ok(<<id:128>>) if id != 0 -> decode.success(#(revision, trace_id))
    _ -> decode.failure(#(revision, ""), "a nonzero 16-byte trace ID")
  }
}

fn asked(
  hub: Hub,
  operation: api.Operation,
  body: String,
  done: Decoder(Said(value)),
) -> Result(Said(value), hub.Failure) {
  use #(status, text) <- result.try(hub.answer(
    hub,
    operation,
    body,
    [],
    check_ms,
  ))
  case status {
    200 | 202 -> hub.read(text, done, "the settings")
    422 ->
      hub.read(
        text,
        decode.one_of(wrong(), [no_answer()]),
        "why the settings are refused",
      )
    _ -> Error(hub.refusal(status, text))
  }
}

fn model_body(candidate: Candidate) -> String {
  let key = case candidate.key {
    Some(key) -> [#("key", json.string(key))]
    None -> []
  }
  let numbers =
    list.map(candidate.numbers, fn(number) { #(number.0, json.int(number.1)) })
  json.to_string(
    json.object(
      list.flatten([
        [
          #("url", json.string(candidate.url)),
          #("model", json.string(candidate.model)),
        ],
        key,
        numbers,
      ]),
    ),
  )
}

/// The settings as this hub tells them, and as a hub with one chat did.
pub fn state() -> Decoder(State) {
  use connected <- decode.field("connected", decode.bool)
  use revision <- decode.field("revision", decode.int)
  use live <- decode.field("live", decode.bool)
  use url <- decode.subfield(["model", "url"], decode.string)
  use model <- decode.subfield(["model", "model"], decode.string)
  use chats <- decode.then(chats())
  decode.success(State(connected:, revision:, live:, url:, model:, chats:))
}

fn chats() -> Decoder(List(String)) {
  let listed =
    decode.at(["chats"], decode.list(decode.at(["kind"], decode.string)))
  let one = {
    use kind <- decode.subfield(["chat", "kind"], decode.string)
    decode.success(case kind {
      "none" -> []
      _ -> [kind]
    })
  }
  decode.one_of(listed, or: [one])
}

fn checked() -> Decoder(Said(Nil)) {
  use ok <- decode.field("ok", decode.bool)
  case ok {
    True -> decode.success(Done(Nil))
    False -> no_answer()
  }
}

fn stored() -> Decoder(Said(Int)) {
  use revision <- decode.then(revision())
  decode.success(Done(revision))
}

fn no_answer() -> Decoder(Said(value)) {
  use category <- decode.field("category", decode.string)
  use detail <- decode.optional_field("detail", "", decode.string)
  decode.success(NoAnswer(category, detail))
}

fn wrong() -> Decoder(Said(value)) {
  use setting <- decode.field("field", decode.string)
  decode.success(Wrong(setting))
}

/// Until the restarted hub serves the stored settings.
pub fn wait(
  hub: Hub,
  revision: Int,
  pause: fn() -> Nil,
) -> Result(Nil, hub.Failure) {
  waited(hub, revision, pause, restart_tries)
}

fn waited(
  hub: Hub,
  revision: Int,
  pause: fn() -> Nil,
  left: Int,
) -> Result(Nil, hub.Failure) {
  pause()
  case read(hub) {
    Ok(state) if state.live && state.revision >= revision -> Ok(Nil)
    _ if left > 0 -> waited(hub, revision, pause, left - 1)
    Ok(_) -> Error(hub.Unreadable("it did not take the new settings"))
    Error(failure) -> Error(failure)
  }
}
