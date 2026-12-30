//// The locally recorded checks and the corresponding admin-only hub response.

import cli/api
import cli/hub.{type Hub}
import cli/setup/team_input.{type Problem, BadStatus}
import cli/setup/world.{type Terminal}
import ffi
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import simplifile

pub type Status {
  Status(skipped: List(String), not_checked: List(String))
}

pub fn encode(status: Status) -> String {
  json.object([
    #("skipped", json.array(status.skipped, json.string)),
    #("not_checked", json.array(status.not_checked, json.string)),
  ])
  |> json.to_string
}

fn decoder() -> decode.Decoder(Status) {
  use skipped <- decode.field("skipped", decode.list(decode.string))
  use not_checked <- decode.field("not_checked", decode.list(decode.string))
  decode.success(Status(skipped:, not_checked:))
}

pub fn local(directory: String) -> Result(Status, Problem) {
  use text <- result.try(
    simplifile.read(directory <> "/status.json")
    |> result.replace_error(BadStatus),
  )
  json.parse(text, decoder()) |> result.replace_error(BadStatus)
}

pub fn live(
  hub: Hub,
  trust: ffi.Authorities,
  headers: List(#(String, String)),
) -> Result(Status, hub.Failure) {
  use body <- result.try(hub.call_trusting(
    hub,
    api.SetupStatus,
    "",
    headers,
    trust,
  ))
  hub.read(body, decoder(), "team setup status")
}

pub fn show(terminal: Terminal, status: Status) -> Nil {
  case status.skipped {
    [] -> terminal.say("No optional steps were skipped.")
    skipped ->
      list.each(skipped, fn(step) {
        case step {
          "chat" -> terminal.say("Skipped: Chat integration.")
          "public_address" ->
            terminal.say("Skipped: Public address DNS and TLS probe.")
          _ -> terminal.say("Skipped: An unrecognized optional step.")
        }
      })
  }
  list.each(status.not_checked, fn(step) {
    case step {
      "sign_in" ->
        terminal.say(
          "Not checked by setup: generation did not test the OIDC client secret or redirect registration. Run `kumonren setup verify --team HTTPS_URL` after startup to verify sign-in.",
        )
      _ -> terminal.say("Not checked: An unrecognized step.")
    }
  })
}
