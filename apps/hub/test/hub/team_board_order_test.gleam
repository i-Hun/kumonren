//// Team order is shared, but only the member's own move is a replay.

import gleam/dynamic/decode
import gleam/json
import gleam/option.{Some}
import hub/api_session_support as browser
import hub/support
import hub/team_board_support.{type World} as board
import people
import rights

fn ids(world: World) -> List(String) {
  let assert #(200, body) = board.get(world, board.board_path(world.team))
  let assert Ok(ids) =
    json.parse(
      body,
      decode.at(["tasks"], decode.list(decode.at(["id"], decode.string))),
    )
  ids
}

pub fn a_retry_never_undoes_another_members_move_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "First", people.local_user.id)
  let anchor = board.added(world, "Second", world.bo.id)
  let url = board.board_path(world.team) <> "/" <> id <> "/order"
  let move = fn(side) {
    [
      #("column", json.string("todo")),
      #("anchor", json.string(anchor)),
      #("side", json.string(side)),
    ]
  }
  let first = fn() { board.post(world, url, "move", move("after")) }
  assert first() == #(200, "{\"replayed\":false}")
  assert ids(world) == [anchor, id]
  let #(context, session, member) = browser.company(world.context, "Other")
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(world.database),
      scope: "team/" <> world.team,
      member:,
      role: Some(rights.Member),
      seen: 0,
      person: world.admin,
    )
  let other = fn() {
    let request =
      support.post(url, "", "move", move("before"))
      |> browser.with_cookie(session.cookie)
      |> browser.with_key(session.form_key)
    support.send(context, request)
  }
  assert other() == #(200, "{\"replayed\":false}")
  assert first() == #(200, "{\"replayed\":true}")
  assert ids(world) == [id, anchor]
  board.leave(world, member)
  assert other() == #(404, "{\"error\":\"unknown_session\"}")
}
