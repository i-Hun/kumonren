//// The real poller tells the starter of a newly waiting team card.

import exception
import ffi
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{Context}
import hub/mattermost/poller
import hub/mattermost_card_news_database as faults
import hub/mattermost_support.{type Hub, type Person}
import hub/support.{type Turn}
import hub/team_board/settle
import hub/team_board_review_test as review
import hub/team_board_support.{type World, World} as board
import mattermost
import mattermost_notice
import people
import pog
import rights
import sessions
import task_waiting

pub fn the_starter_of_a_team_card_hears_once_that_it_waits_test() -> Nil {
  use hub, world <- with_board
  let title = support.fresh("Totals")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  submitted(world, id, turn)

  let owner =
    mattermost_support.Person(
      ..mattermost_support.person(),
      id: people.local_user.id,
    )
  use <- exception.defer(fn() {
    let _ = mattermost.unlink(hub.store, owner.id)
    Nil
  })
  let assert [notice] = news(link(hub, owner), title)
  assert string.contains(notice, "A card of your team waits for you")
  assert poll(hub, owner, title) == []

  let note = support.fresh("Recheck totals")
  let assert #(200, _) =
    board.act(world, id, "send_back", [
      #("note", json.string(note)),
      ..board.at(board.revision(world, id))
    ])
  assert poll(hub, owner, title) == []
  let assert #(200, _) =
    board.act(world, id, "start", board.at(board.revision(world, id)))
  let #(next, _) = board.engine_takes(world, note)
  submitted(world, id, next)
  let assert [_] = poll(hub, owner, title)
  assert poll(hub, owner, title) == []
}

pub fn a_declared_block_notifies_the_starter_again_after_unblocking_test() -> Nil {
  use hub, world, owner <- with_starter
  let title = support.fresh("Move the files")
  let id = board.added(world, title, "agent")
  let first = start(world, id, title)
  blocked(world, id, first)
  let assert [notice] = poll(hub, owner, title)
  assert string.contains(notice, "cannot continue")
  assert poll(hub, owner, title) == []

  let assert #(200, _) =
    board.act(world, id, "unblock", board.at(board.revision(world, id)))
  assert poll(hub, owner, title) == []
  blocked(world, id, start(world, id, title))
  let assert [_] = poll(hub, owner, title)
  assert poll(hub, owner, title) == []
}

pub fn agent_review_does_not_notify_until_the_card_needs_a_person_test() -> Nil {
  use hub, world, owner <- with_starter
  let world = review.autonomous(world)
  let title = support.fresh("Review the export")
  let policy = review.policy(review.reviewer(world), 3, 4_000_000_000, 500)
  let assert #(200, created) = review.create(world, title, policy)
  let id = board.text(created, ["task", "id"])
  board.complete(world, start(world, id, title), review.result)
  settle.pass(world.context)
  let #(reviewer, _) = review.take(world, id, 1)
  assert poll(hub, owner, title) == []

  review.answer(world, reviewer, "Looks good.")
  settle.pass(world.context)
  assert board.status(world, id) == "review"
  assert string.contains(
    board.read(world, id),
    "missing or invalid review evidence",
  )
  let assert [_] = poll(hub, owner, title)
  assert poll(hub, owner, title) == []
}

pub fn stopped_runs_and_transient_blocks_do_not_notify_test() -> Nil {
  use hub, world, owner <- with_starter
  let title = support.fresh("Short interruption")
  let id = board.added(world, title, "agent")
  let first = start(world, id, title)
  let assert #(200, _) =
    board.act(world, id, "stop", board.at(board.revision(world, id)))
  let assert #(200, _) =
    support.call(world.context, first, first.token, "stopped", "stopped", [])
  assert board.status(world, id) == "ready"
  assert poll(hub, owner, title) == []

  let next = start(world, id, title)
  let assert Ok(_) =
    sessions.fail_turn(
      world.context.turns,
      turn_id: next.id,
      claim_number: 1,
      code: "engine_died",
    )
  settle.pass(world.context)
  let card = board.read(world, id)
  assert board.text(card, ["task", "status"]) == "blocked"
  assert board.text(card, ["task", "block", "reason"]) == "transient"
  assert poll(hub, owner, title) == []
}

pub fn an_inactive_starter_is_not_notified_until_active_test() -> Nil {
  use hub, world, owner <- with_starter
  let #(_, title) = waiting(world)
  let inactive =
    Context(..hub.context, is_active: fn(person) { Ok(person != owner.id) })
  assert poll(mattermost_support.Hub(..hub, context: inactive), owner, title)
    == []
  let assert [_] = poll(hub, owner, title)
  Nil
}

pub fn a_starter_who_lost_board_access_is_not_notified_test() -> Nil {
  use hub, world, owner <- with_starter
  let #(_, title) = waiting(world)
  board.leave(world, owner.id)
  assert poll(hub, owner, title) == []

  let assert Ok(_) =
    rights.change_role(
      rights.postgres(hub.database),
      scope: "team/" <> world.team,
      member: owner.id,
      role: Some(rights.Member),
      seen: 2,
      person: world.admin,
    )
  let assert [_] = poll(hub, owner, title)
  Nil
}

pub fn a_definite_retry_is_not_marked_and_can_send_next_pass_test() -> Nil {
  retries(mattermost.refused(429))
}

pub fn an_outside_window_refusal_is_not_marked_and_can_send_next_pass_test() -> Nil {
  retries(mattermost.outside_window)
}

pub fn a_terminal_refusal_is_not_retried_test() -> Nil {
  marks(mattermost.refused(403))
}

pub fn an_ambiguous_send_is_not_retried_test() -> Nil {
  marks(mattermost_notice.no_reply(ffi.HttpTimeout))
}

pub fn an_unreadable_task_wait_prevents_a_send_test() -> Nil {
  use hub, world, owner <- with_starter
  let #(_, title) = waiting(world)
  faults.with_limited_tasks(hub, faults.UnreadableWait, fn(restricted) {
    let assert Error(pog.PostgresqlError(code: "42501", ..)) =
      task_waiting.team_cards(restricted.context.database)
    assert poll(restricted, owner, title) == []
  })
  let assert [_] = poll(hub, owner, title)
  Nil
}

pub fn a_successful_send_whose_receipt_cannot_be_written_can_duplicate_test() -> Nil {
  use hub, world, owner <- with_starter
  let #(id, title) = waiting(world)
  let selected = faults.current_wait(hub, id)
  let assert [first] =
    faults.with_limited_tasks(hub, faults.UnwritableReceipt, fn(restricted) {
      let database = restricted.context.database
      assert task_waiting.current_title(database, selected) == Ok(Some(title))
      let assert Error(pog.PostgresqlError(code: "42501", ..)) =
        task_waiting.mark_handled(database, selected)
      poll(restricted, owner, title)
    })
  assert task_waiting.current_title(hub.database, selected) == Ok(Some(title))
  assert poll(hub, owner, title) == [first]
  assert task_waiting.current_title(hub.database, selected) == Ok(None)
  assert poll(hub, owner, title) == []
}

pub fn an_unhandled_wait_past_25_hours_can_still_retry_test() -> Nil {
  use hub, world, owner <- with_starter
  let #(id, title) = waiting(world)
  let assert [first] =
    news(attempt(hub, owner, Error(mattermost.refused(429))), title)
  faults.age_wait(hub.database, "team/" <> world.team, id)
  assert poll(hub, owner, title) == [first]
  assert poll(hub, owner, title) == []
}

fn with_board(run: fn(Hub, World) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  use admin <- company_people.with_administrator(hub.database)
  let context = support.with_sandboxes(hub.context)
  support.drain(context)
  use <- exception.defer(fn() { support.drain(context) })
  let team = company_people.team_of(hub.database, admin, people.local_user.id)
  let bo = company_people.someone(hub.database, "Bo")
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(hub.database),
      scope: "team/" <> team,
      member: bo.id,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  let world = World(context:, database: hub.database, admin:, team:, bo:)
  board.set_default(world)
  run(hub, world)
}

pub fn with_starter(run: fn(Hub, World, Person) -> Nil) -> Nil {
  use hub, world <- with_board
  // The local user creates the card; a different board member starts it.
  let owner =
    mattermost_support.Person(..mattermost_support.person(), id: world.bo.id)
  use <- exception.defer(fn() {
    let _ = mattermost.unlink(hub.store, owner.id)
    Nil
  })
  let _ = link(hub, owner)
  let assert Ok(Some(_)) = mattermost.chat_of(hub.store, owner.id)
  run(hub, world, owner)
}

pub fn start(world: World, id: String, marker: String) -> Turn {
  let assert #(200, _) =
    board.act_as(
      world,
      world.bo,
      id,
      "start",
      board.at(board.revision(world, id)),
    )
  let #(turn, _) = board.engine_takes(world, marker)
  turn
}

pub fn submitted(world: World, id: String, turn: Turn) -> Nil {
  board.complete(world, turn, "The answer")
  settle.pass(world.context)
  assert board.status(world, id) == "review"
}

fn blocked(world: World, id: String, turn: Turn) -> Nil {
  let assert #(200, reply) =
    support.call(world.context, turn, turn.token, "send", "give-up", [
      #("call_id", json.string("give-up")),
      #("tool", json.string("card_blocked")),
      #(
        "arguments",
        json.string("{\"reason\":\"No access to the repository.\"}"),
      ),
    ])
  assert string.contains(reply, "will be blocked")
  board.complete(world, turn, "{\"text\":\"I moved the first three files.\"}")
  settle.pass(world.context)
  assert board.status(world, id) == "blocked"
}

pub fn waiting(world: World) -> #(String, String) {
  let title = support.fresh("Totals")
  let id = board.added(world, title, "agent")
  submitted(world, id, start(world, id, title))
  #(id, title)
}

fn link(hub: Hub, person: Person) -> List(String) {
  let assert Ok(code) = mattermost.issue_code(hub.store, person.id)
  let post = mattermost_support.post(person, "link " <> code)
  mattermost_support.pass(hub, person, [post])
  mattermost_support.said(hub, person)
}

pub fn news(said: List(String), title: String) -> List(String) {
  list.filter(said, fn(line) {
    string.contains(line, "waits for you") && string.contains(line, title)
  })
}

fn attempt(
  hub: Hub,
  person: Person,
  reply: Result(Nil, mattermost.ApiFailure),
) -> List(String) {
  let send = fn(channel, text) {
    process.send(hub.sent, mattermost_support.Sent(channel, text))
    reply
  }
  poller.pass(mattermost_support.with_mattermost(hub, [], [], send))
  mattermost_support.said(hub, person)
}

pub fn poll(hub: Hub, person: Person, title: String) -> List(String) {
  news(attempt(hub, person, Ok(Nil)), title)
}

fn retries(failure: mattermost.ApiFailure) -> Nil {
  use hub, world, owner <- with_starter
  let #(_, title) = waiting(world)
  let assert [first] = news(attempt(hub, owner, Error(failure)), title)
  assert poll(hub, owner, title) == [first]
  assert poll(hub, owner, title) == []
}

fn marks(failure: mattermost.ApiFailure) -> Nil {
  use hub, world, owner <- with_starter
  let #(_, title) = waiting(world)
  let assert [_] = news(attempt(hub, owner, Error(failure)), title)
  assert poll(hub, owner, title) == []
}
