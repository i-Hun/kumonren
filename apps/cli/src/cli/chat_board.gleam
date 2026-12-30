//// The read-only task board, in the scope of the conversation on screen.

import cli/api
import cli/chat_screen.{type Screen}
import cli/hub.{type Hub}
import gleam/dynamic/decode
import gleam/option.{type Option, None, Some}
import gleam/result

pub fn show(hub: Hub, screen: Screen, team: Option(String)) -> Nil {
  let scope = case team {
    None -> "Personal"
    Some(team) -> team
  }
  let rows = {
    use body <- result.try(hub.call(hub, api.Board(team), "", []))
    hub.read(body, decode.at(["tasks"], decode.list(card())), "the board")
  }
  chat_screen.panel(screen, "Cards: " <> scope, case rows {
    Ok([]) -> ["No cards."]
    Ok(cards) -> cards
    Error(failure) -> [hub.describe(failure)]
  })
}

fn card() -> decode.Decoder(String) {
  use title <- decode.field("title", decode.string)
  use status <- decode.field("status", decode.string)
  decode.success("[" <> status <> "] " <> title)
}
