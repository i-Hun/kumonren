import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import hub/support
import hub/team_board/settle
import hub/team_board_review_test as fixture
import hub/team_board_support as board

pub fn a_prose_reply_leaves_the_card_for_a_person_test() -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  use prose <- list.each(["Looks good.", "Looks good.\nThe totals match."])
  let #(id, worker) = fixture.start(world, 3)
  board.complete(world, worker, fixture.result)
  settle.pass(world.context)
  let #(review, _) = fixture.take(world, id, 1)
  fixture.answer(world, review, prose)
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert board.text(shown, ["stop_reason"])
    == "review: missing or invalid review evidence"
  assert board.act(world, id, "accept", board.at(1)).0 == 200
  assert board.status(world, id) == "done"
}

pub fn a_stopped_verifier_hands_the_card_to_a_person_test() -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  let verifier = fixture.reviewer(world)
  let title = support.fresh("Verify the totals")
  let assert #(200, created) =
    board.post(world, board.board_path(world.team), support.fresh("create"), [
      #("title", json.string(title)),
      #("body", json.string("Export the totals.")),
      #("assignee", json.string("agent")),
      #(
        "check",
        json.object([
          #("by", json.string("agent")),
          #("verifier", json.string(verifier)),
          #("checks", json.array(["totals"], json.string)),
          #("max_attempts", json.int(3)),
          #("deadline", json.int(4_000_000_000)),
          #("budget_micro", json.int(500)),
        ]),
      ),
    ])
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, title)
  board.complete(world, worker, fixture.result)
  settle.pass(world.context)
  let #(turn, _) = board.engine_takes(world, "Verify " <> id)
  let active = board.read(world, id)
  let steps = decode.list(decode.string)
  assert json.parse(active, decode.at(["check", "by"], steps))
    == Ok(["verifier"])
  assert json.parse(active, decode.at(["check", "missing"], steps))
    == Ok(["verifier"])
  let assert Ok(check) =
    json.parse(
      active,
      decode.at(["check"], decode.dict(decode.string, decode.dynamic)),
    )
  assert !dict.has_key(check, "handoff")

  fixture.answer(world, turn, "Looks good.")
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert json.parse(shown, decode.at(["check", "by"], steps)) == Ok(["person"])
  assert json.parse(shown, decode.at(["check", "missing"], steps))
    == Ok(["person"])
  assert board.text(shown, ["check", "policy", "verifier"]) == verifier
  assert board.text(shown, ["check", "handoff", "note"])
    == "review: missing or invalid review evidence"
  assert board.text(shown, ["check", "handoff", "code"])
    == "review_invalid_evidence"
}
