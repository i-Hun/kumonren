//// How the cards end that a limited card led to: a person accepts them, as
//// their calls wait for one.

import audit
import autonomy_ceiling
import delegation
import gleam/erlang/process
import gleam/json
import gleam/option.{Some}
import gleam/string
import hub/autonomy.{Full}
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/gateway
import hub/openapi.{Array, Text} as doc
import hub/send_support
import hub/stuck_support.{type Owner, Owner} as board
import hub/support.{type Turn}
import hub/team_board/personal
import hub/team_board/settle
import hub/team_board/shared
import hub/team_board/start
import hub/team_board/stuck_state
import hub/team_board_support.{World} as team
import person_autonomy.{type Level, ReversibleOnly, Unlimited, Yolo}
import pog
import sessions
import storage
import tasks

fn limit(db: pog.Connection, board: String, card: String, level: Level) -> Nil {
  let assert Ok(_) = {
    use tx <- storage.transaction(db, fn(failure) { failure })
    autonomy_ceiling.set(tx, board:, task: Some(card), level:)
  }
  Nil
}

fn limited(owner: Owner, card: String, level: Level) -> Nil {
  limit(owner.context.database, "person/" <> owner.id, card, level)
}

/// The run of a card that a conversation in Yolo mode made.
fn with_run(run: fn(Owner, String, Turn) -> Nil) -> Nil {
  use owner <- board.with_newcomer
  let owner = Owner(..owner, context: Context(..owner.context, autonomy: Full))
  let title = support.fresh("first")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  board.conversation_mode(owner, id, person_autonomy.Chosen(Yolo))
  run(owner, id, turns.take(owner.context, title).0)
}

/// The card that this run makes, after both have ended.
fn next(owner: Owner, turn: Turn) -> String {
  let title = support.fresh("next")
  let id = board.add(owner, turn, title)
  turns.finish(owner.context, turn, "Added")
  personal.dispatch(owner.context)
  board.run_cards(owner, [title], "The result")
  id
}

fn waits_for_its_person(owner: Owner, id: String) -> Bool {
  let db = owner.context.database
  let card = board.card(owner, id)
  case stuck_state.of(db, "person/" <> owner.id, card) {
    Ok(Some(stuck)) -> card.status == tasks.Review && stuck.kept_by_person
    Ok(_) | Error(_) -> False
  }
}

pub fn a_person_accepts_what_a_card_of_a_limited_run_did_test() -> Nil {
  use owner, id, turn <- with_run
  limited(owner, id, ReversibleOnly)
  let made = next(owner, turn)
  assert string.contains(board.history(owner, made), "\"review_required\":true")
  settle.pass(owner.context)
  assert waits_for_its_person(owner, made)
}

pub fn a_limit_that_was_taken_away_leaves_the_new_card_alone_test() -> Nil {
  use owner, id, turn <- with_run
  limited(owner, id, ReversibleOnly)
  let made = next(owner, turn)
  limited(owner, id, Unlimited)
  settle.pass(owner.context)
  assert board.card(owner, made).status == tasks.Done
}

/// A limit of another card on the board changes nothing here.
pub fn a_card_without_a_limit_ends_by_itself_test() -> Nil {
  use owner, _, turn <- with_run
  limited(owner, "another", ReversibleOnly)
  let made = next(owner, turn)
  settle.pass(owner.context)
  assert board.card(owner, made).status == tasks.Done
}

pub fn a_person_accepts_the_cards_of_a_project_of_a_limited_run_test() -> Nil {
  use owner, id, turn <- with_run
  limited(owner, id, ReversibleOnly)
  let title = support.fresh("part")
  let part =
    json.object([
      #("title", json.string(title)),
      #("body", json.string("Goal of " <> title)),
      #("assignee", json.string("agent")),
    ])
  let assert #(200, planned) =
    support.call(owner.context, turn, turn.token, "tasks", "plan", [
      #("action", json.string("plan")),
      #("title", json.string(support.fresh("project"))),
      #("body", json.string("Goal")),
      #("cards", json.preprocessed_array([part])),
    ])
  let assert Array([card]) = doc.at(doc.parse(planned), ["planned", "cards"])
  let assert Text(made) = doc.at(card, ["id"])
  turns.finish(owner.context, turn, "Planned")
  personal.dispatch(owner.context)
  board.run_cards(owner, [title], "The result")
  settle.pass(owner.context)
  assert waits_for_its_person(owner, made)
}

/// A hub whose calls of `send` have somewhere to go.
fn receiving(context: Context) -> Context {
  let receiver = fn(_) { Ok("delivered") }
  let send = Some(gateway.Gateway("http://receiver/send", receiver))
  Context(..context, autonomy: Full, send:, approval_seconds: 600)
}

/// Splits one part off in the background, which ends. Gives its card.
fn split_off(context: Context, lead: Turn) -> String {
  let title = support.fresh("Part")
  let arguments =
    turns.arguments([turns.part(title, "")], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let assert #(200, _) = turns.call(context, lead, arguments)
  let #(turn, _) = turns.take(context, title)
  assert send_support.send(context, turn, "c1", send_support.arguments)
    == send_support.waiting
  turns.finish(context, turn, "The result")
  delegation.task_id(lead.id, "split", 0)
}

pub fn a_person_accepts_a_part_that_a_limited_run_split_off_test() -> Nil {
  use owner, id, turn <- with_run
  let context = receiving(owner.context)
  limited(owner, id, ReversibleOnly)
  let part = split_off(context, turn)
  assert string.contains(
    board.history(owner, part),
    "\"card\":null,\"effective\":\"reversible\"",
  )
  settle.pass(context)
  assert waits_for_its_person(owner, part)
}

/// The owner runs a stopped part again, in a conversation that split nothing.
pub fn a_part_that_runs_again_keeps_the_limit_of_its_lead_test() -> Nil {
  use owner, id, turn <- with_run
  let context = receiving(owner.context)
  let owner = Owner(..owner, context:)
  limited(owner, id, ReversibleOnly)
  let title = support.fresh("Part")
  let arguments =
    turns.arguments([turns.part(title, "")], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let assert #(200, _) = turns.call(context, turn, arguments)
  let #(first, _) = turns.take(context, title)
  let part = delegation.task_id(turn.id, "split", 0)
  let assert Ok(Some(session)) =
    delegation.executor(context.database, part, turn.id)
  let assert Ok(_) = sessions.stop_turn(context.turns, session, first.id)
  let assert Ok(_) = sessions.confirm_stop(context.turns, first.id, 1)
  settle.pass(context)
  let found = board.card(owner, part)
  let mine = shared.personal(context, owner.id, audit.Person(owner.id))
  let assert Ok(_) = start.run(mine, owner.id, found, found.claim_no)
  let #(again, _) = turns.take(context, title)
  assert send_support.send(context, again, "c1", send_support.arguments)
    == send_support.waiting
  let made = next(owner, again)
  settle.pass(context)
  assert waits_for_its_person(owner, made)
  assert waits_for_its_person(owner, part)
}

pub fn a_person_accepts_a_part_of_a_limited_card_of_a_team_test() -> Nil {
  use world <- turns.with_board
  let context = receiving(world.context)
  let world = World(..world, context:)
  let lead = turns.lead(world)
  limit(world.database, "team/" <> world.team, lead.task, ReversibleOnly)
  let part = split_off(context, lead.turn)
  let shown = team.read(world, part)
  assert team.text(shown, ["autonomy", "effective"]) == "reversible"
  settle.pass(context)
  assert team.status(world, part) == "review"
}

/// The limit that a person set on the card of the part itself.
pub fn a_limit_of_a_part_holds_for_its_calls_test() -> Nil {
  use world <- turns.with_board
  let context = receiving(world.context)
  let lead = turns.lead(world)
  let title = support.fresh("Part")
  turns.splits(context, lead.turn, [turns.part(title, "")])
  let part = delegation.task_id(lead.turn.id, "split", 0)
  limit(world.database, "team/" <> world.team, part, ReversibleOnly)
  let send = send_support.send(context, _, "c1", send_support.arguments)
  assert send(turns.take(context, title).0) == send_support.waiting
}

/// The end of a card waits for a change of its limit that is not visible yet.
pub fn a_limit_in_flight_holds_for_the_end_of_a_card_test() -> Nil {
  use owner, id, turn <- with_run
  turns.finish(owner.context, turn, "The result")
  // Another hub, with connections of its own.
  use other <- support.with_database
  let begun = process.new_subject()
  process.spawn(fn() {
    let assert Ok(_) = {
      use tx <- storage.transaction(other, fn(failure) { failure })
      let assert Ok(_) =
        autonomy_ceiling.set(
          tx,
          board: "person/" <> owner.id,
          task: Some(id),
          level: ReversibleOnly,
        )
      process.send(begun, Nil)
      process.sleep(700)
      Ok(Nil)
    }
  })
  let assert Ok(Nil) = process.receive(begun, 5000)
  settle.pass(owner.context)
  assert waits_for_its_person(owner, id)
}
