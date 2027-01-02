//// Every operation of the client is one of `docs/openapi.json`.

import cli/api
import cli/command
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import simplifile

pub fn every_operation_is_described_test() -> Nil {
  let assert Ok(document) = simplifile.read("../../docs/openapi.json")
  use place <- list.each([
    command.Place(None, "c"),
    command.Place(Some("t"), "c"),
  ])
  use operation <- list.each([
    api.Ways,
    api.Me,
    api.Setup,
    api.SetupStatus,
    api.CheckModel,
    api.SaveModel,
    api.SaveChat,
    api.SaveLangfuse,
    api.DisableLangfuse,
    api.SignOut,
    api.MachineClaim,
    api.MachineComplete,
    api.Spend,
    api.Conversations(None),
    api.Events("u"),
    api.Steps("u", "1.2.3"),
    api.Read(place),
    api.Board(place.team),
    api.Send(place),
    api.StopTurn(place, "u"),
    api.DecideCard(place, "u", "a"),
    api.AnswerQuestion(place, "u", "q"),
  ])
  let method = case api.method(operation) {
    api.Get -> "get"
    api.Post -> "post"
    api.Put -> "put"
    api.Delete -> "delete"
  }
  let summary =
    decode.at(
      ["paths", api.template(operation), method, "summary"],
      decode.string,
    )
  let assert Ok(_) = json.parse(document, summary)
  assert !string.contains(api.path(operation), "{")
}

pub fn a_value_adds_no_segment_test() -> Nil {
  assert api.path(api.Events("../people?x=1"))
    == "/api/v1/turns/%2E%2E%2Fpeople%3Fx%3D1/events"
}

/// The hub does not decode a path, and these ids have a colon.
pub fn the_id_of_a_card_keeps_its_colon_test() -> Nil {
  let place = command.Place(None, "c")
  assert api.path(api.DecideCard(place, "u", "send:ab"))
    |> string.ends_with("/approvals/send:ab")
  assert api.path(api.AnswerQuestion(place, "u", "ask:ab"))
    |> string.ends_with("/questions/ask:ab")
}
