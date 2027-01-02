//// The operations of the public API that this client uses, each as
//// `docs/openapi.json` describes it; a test compares the two.

import cli/command.{type Place}
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/uri

pub type Method {
  Get
  Post
  Put
  Delete
}

pub type Operation {
  Ways
  Me
  Setup
  SetupStatus
  CheckModel
  SaveModel
  SaveChat
  SaveLangfuse
  DisableLangfuse
  SignOut
  MachineClaim
  MachineComplete
  Spend
  Conversations(cursor: Option(String))
  Events(turn: String)
  /// What is new after the cursor of the last answer, empty for the first one.
  Steps(turn: String, after: String)
  Read(place: Place)
  Board(team: Option(String))
  Send(place: Place)
  StopTurn(place: Place, turn: String)
  DecideCard(place: Place, turn: String, card: String)
  AnswerQuestion(place: Place, turn: String, question: String)
}

pub fn method(operation: Operation) -> Method {
  case operation {
    Ways
    | Me
    | Setup
    | SetupStatus
    | Spend
    | Conversations(..)
    | Events(..)
    | Steps(..)
    | Read(..)
    | Board(..) -> Get
    CheckModel
    | Send(..)
    | StopTurn(..)
    | DecideCard(..)
    | AnswerQuestion(..)
    | MachineClaim
    | MachineComplete -> Post
    SaveModel | SaveChat | SaveLangfuse -> Put
    DisableLangfuse | SignOut -> Delete
  }
}

/// The path as the description writes it, with names in braces.
pub fn template(operation: Operation) -> String {
  case operation {
    Ways -> "/api/v1/sign-in"
    Me -> "/api/v1/me"
    Setup -> "/api/v1/setup"
    SetupStatus -> "/api/v1/setup/status"
    CheckModel -> "/api/v1/setup/check"
    SaveModel -> "/api/v1/setup/model"
    SaveChat -> "/api/v1/setup/chat"
    SaveLangfuse | DisableLangfuse -> "/api/v1/setup/langfuse"
    SignOut -> "/api/v1/browser-session"
    MachineClaim -> "/api/v1/machine/claim"
    MachineComplete -> "/api/v1/machine/complete"
    Spend -> "/api/v1/spend"
    Conversations(..) -> "/api/v1/sessions"
    Events(..) -> "/api/v1/turns/{turn_id}/events"
    Steps(..) -> "/api/v1/turns/{turn_id}/steps"
    Read(place) -> conversation(place)
    Board(None) -> "/api/v1/board"
    Board(Some(_)) -> "/api/v1/teams/{team}/board"
    Send(place) -> conversation(place) <> "/messages"
    StopTurn(place, _) -> conversation(place) <> "/turns/{turn_id}/stop"
    DecideCard(place, _, _) ->
      conversation(place) <> "/turns/{turn_id}/approvals/{id}"
    AnswerQuestion(place, _, _) ->
      conversation(place) <> "/turns/{turn_id}/questions/{id}"
  }
}

fn conversation(place: Place) -> String {
  case place.team {
    None -> "/api/v1/sessions/{name}"
    Some(_) -> "/api/v1/teams/{team}/sessions/{name}"
  }
}

/// The template with its names filled in.
pub fn path(operation: Operation) -> String {
  let template = template(operation)
  case operation {
    Ways
    | Me
    | Setup
    | SetupStatus
    | CheckModel
    | SaveModel
    | SaveChat
    | SaveLangfuse
    | DisableLangfuse
    | SignOut
    | Spend
    | Conversations(None)
    | Board(None)
    | MachineClaim
    | MachineComplete -> template
    Conversations(Some(cursor)) ->
      template <> "?cursor=" <> uri.percent_encode(cursor)
    Events(turn) | Steps(turn, "") -> fill(template, "{turn_id}", turn)
    Steps(turn, after) ->
      fill(template, "{turn_id}", turn)
      <> "?after="
      <> uri.percent_encode(after)
    Board(Some(team)) -> fill(template, "{team}", team)
    Read(place) | Send(place) -> at(template, place)
    StopTurn(place, turn) -> fill(at(template, place), "{turn_id}", turn)
    DecideCard(place, turn, id) | AnswerQuestion(place, turn, id) ->
      at(template, place)
      |> fill("{turn_id}", turn)
      |> fill("{id}", id)
  }
}

fn at(template: String, place: Place) -> String {
  let named = fill(template, "{name}", place.name)
  case place.team {
    None -> named
    Some(team) -> fill(named, "{team}", team)
  }
}

/// A value never adds a segment: a slash and a dot alone are escaped too. A
/// colon stays, as the ids of cards and questions have one and the hub compares a
/// path as it is written.
fn fill(template: String, name: String, value: String) -> String {
  let escaped =
    uri.percent_encode(value)
    |> string.replace("/", "%2F")
    |> string.replace(".", "%2E")
    |> string.replace("%3A", ":")
  string.replace(template, name, escaped)
}
