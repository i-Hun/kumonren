//// The priority of a card through the router, by a person and by the agent.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/string
import hub/support
import hub/team_board_support as board

const personal = "/api/v1/board"

fn priority(body: String) -> String {
  board.text(body, ["task", "priority"])
}

pub fn a_person_sets_a_priority_and_changes_it_once_per_request_test() -> Nil {
  use world <- board.with_world
  let roots = [personal, board.board_path(world.team)]
  use root <- list.each(roots)
  let key = support.fresh("card")
  let add = fn(wanted) {
    board.post(world, root, key, [
      #("title", json.string("Urgent report")),
      #("body", json.string("Quarterly figures")),
      #("priority", json.string(wanted)),
    ])
  }
  assert add("soon") == #(422, "{\"error\":\"invalid_priority\"}")
  let assert #(200, made) = add("high")
  assert priority(made) == "high"
  assert add("high").0 == 200
  assert add("low") == #(409, "{\"error\":\"idempotency_key_reused\"}")
  let url = root <> "/" <> board.text(made, ["task", "id"]) <> "/actions"
  let set = fn(request, wanted) {
    board.post(world, url, request, [
      #("action", json.string("priority")),
      #("priority", json.string(wanted)),
    ])
  }
  let first = support.fresh("set")
  let assert #(200, urgent) = set(first, "urgent")
  assert priority(urgent) == "urgent"
  let assert #(200, low) = set(support.fresh("set"), "low")
  assert priority(low) == "low"
  let assert #(200, again) = set(first, "urgent")
  assert priority(again) == "low"
  assert set(support.fresh("set"), "soon")
    == #(422, "{\"error\":\"invalid_priority\"}")
  // The page searches the text of every card in the list, closed ones too.
  assert board.post(world, url, support.fresh("cancel"), [
      #("action", json.string("cancel")),
    ]).0
    == 200
  let assert #(200, listed) = board.get(world, root)
  assert string.contains(listed, "Quarterly figures")
}

pub fn the_agent_sets_and_changes_a_priority_test() -> Nil {
  use world <- board.with_world
  let chat = support.claimed(world.context, support.fresh("priority"))
  let call = fn(action, fields) {
    support.call(world.context, chat, chat.token, "tasks", support.fresh("k"), [
      #("action", json.string(action)),
      ..fields
    ])
  }
  let assert #(200, made) =
    call("add", [
      #("title", json.string("Check the draft")),
      #("priority", json.string("high")),
    ])
  assert priority(made) == "high"
  let id = #("task", json.string(board.text(made, ["task", "id"])))
  let assert #(200, changed) =
    call("priority", [id, #("priority", json.string("urgent"))])
  assert priority(changed) == "urgent"
  let assert #(200, listed) = call("list", [])
  let card = {
    use found <- decode.field("id", decode.string)
    use word <- decode.field("priority", decode.string)
    decode.success(#(found, word))
  }
  let assert Ok(cards) =
    json.parse(listed, decode.at(["tasks"], decode.list(card)))
  assert list.key_find(cards, board.text(made, ["task", "id"])) == Ok("urgent")
  assert call("priority", [id]) == #(422, "{\"error\":\"invalid_priority\"}")
  assert call("done", [id, #("priority", json.string("low"))])
    == #(422, "{\"error\":\"invalid_priority\"}")
  board.complete(world, chat, "Checked")
}
