//// A Critical installation lets agent results end without a person, while
//// stricter limits still leave the final decision to a person.

import autonomy_ceiling
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/config
import hub/context
import hub/support
import hub/team_board/settle
import hub/team_board_review_test as review
import hub/team_board_support.{type World, World} as board
import person_autonomy
import storage

fn installation(world: World, setting: Option(String)) -> World {
  let name = "KUMONREN_AUTONOMY"
  let values = dict.from_list(support.settings())
  let values = case setting {
    None -> dict.delete(values, name)
    Some(value) -> dict.insert(values, name, value)
  }
  let assert Ok(settings) = config.read(support.reader(values))
  let context =
    support.with_sandboxes(context.build(world.database, settings, None))
  World(..world, context:)
}

pub fn the_installation_sets_who_accepts_the_default_card_test() -> Nil {
  use #(setting, accepts) <- list.each([
    #(None, False),
    #(Some("full"), False),
    #(Some("critical"), False),
    #(Some("reversible"), True),
    #(Some("read"), True),
  ])
  use world <- board.with_world
  let world = installation(world, setting)
  let path = board.board_path(world.team)
  let assert #(200, checks) = board.get(world, path <> "/checks")
  let #(checker, status) = case accepts {
    False -> #("nobody", "done")
    True -> #("person", "review")
  }
  assert board.text(checks, ["default"]) == checker
  assert json.parse(checks, decode.at(["person_accepts"], decode.bool))
    == Ok(accepts)

  let title = support.fresh("Default check")
  let id = board.added(world, title, "agent")
  assert board.text(board.read(world, id), ["autonomy", "installation"])
    == option.unwrap(setting, "full")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, title)
  board.complete(world, worker, "The result")
  settle.pass(world.context)
  assert board.status(world, id) == status
}

pub fn an_approval_by_a_reviewer_is_enough_at_critical_test() -> Nil {
  use world <- board.with_world
  let world = installation(world, Some("critical"))
  let #(id, worker) = review.start(world, 3)
  board.complete(world, worker, review.result)
  settle.pass(world.context)
  assert board.status(world, id) == "review"
  let #(reviewer, header) = review.take(world, id, 1)
  review.answer(world, reviewer, header <> review.approve)
  settle.pass(world.context)
  assert board.status(world, id) == "done"
}

pub fn a_stricter_limit_leaves_the_reviewed_result_for_a_person_test() -> Nil {
  use world <- board.with_world
  let world = installation(world, Some("critical"))
  let #(id, worker) = review.start(world, 3)
  board.complete(world, worker, review.result)
  settle.pass(world.context)
  let #(reviewer, header) = review.take(world, id, 1)
  let assert Ok(_) = {
    use tx <- storage.transaction(world.database, fn(failure) { failure })
    autonomy_ceiling.set(
      tx,
      board: "team/" <> world.team,
      task: Some(id),
      level: person_autonomy.ReversibleOnly,
    )
  }
  review.answer(world, reviewer, header <> review.approve)
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "review"
  let missing = decode.at(["check", "missing"], decode.list(decode.string))
  assert json.parse(shown, missing) == Ok(["person"])
  let assert #(200, _) = board.act(world, id, "accept", board.at(1))
  assert board.status(world, id) == "done"
}
