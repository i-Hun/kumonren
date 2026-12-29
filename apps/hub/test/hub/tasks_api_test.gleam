//// The task board of the personal agent through the router, on PostgreSQL.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context}
import hub/key_support
import hub/support.{type Turn}
import hub/team_board/shared
import people.{type Person}
import pog
import rights
import task_assignments
import task_models
import task_threads
import tasks
import wisp/simulate

type Board {
  Board(context: Context, person: Person, session: String, turn: Turn)
}

/// A new person with an empty board and a turn of theirs.
fn board(database: pog.Connection) -> Board {
  let context = support.hub(database, None)
  let person = company_people.someone(database, "Planner")
  let assert Ok(session) =
    context.conversations.open(person.id, "plan", support.fresh("s"))
  Board(context:, person:, session:, turn: next_turn(context, person, session))
}

fn next_turn(context: Context, person: Person, session: String) -> Turn {
  let question = "Plan " <> support.fresh(session)
  let assert Ok(_) =
    context.accept_message(session, support.fresh("r"), question, person.id)
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

fn ask(
  board: Board,
  key: String,
  fields: List(#(String, String)),
) -> #(Int, String) {
  let body = list.map(fields, fn(field) { #(field.0, json.string(field.1)) })
  support.call(board.context, board.turn, board.turn.token, "tasks", key, body)
}

type Seen {
  Seen(
    id: String,
    title: String,
    body: String,
    status: String,
    parts: List(String),
  )
}

fn seen() -> decode.Decoder(Seen) {
  use id <- decode.field("id", decode.string)
  use title <- decode.field("title", decode.string)
  use body <- decode.optional_field("body", "-", decode.string)
  use status <- decode.field("status", decode.string)
  use parts <- decode.field("parts", decode.list(decode.string))
  decode.success(Seen(id:, title:, body:, status:, parts:))
}

fn one(answer: #(Int, String)) -> Seen {
  let assert #(200, body) = answer
  let assert Ok(task) = json.parse(body, decode.at(["task"], seen()))
  task
}

fn many(answer: #(Int, String)) -> List(Seen) {
  let assert #(200, body) = answer
  let assert Ok(found) =
    json.parse(body, decode.at(["tasks"], decode.list(seen())))
  found
}

fn all(board: Board) -> List(Seen) {
  many(ask(board, support.fresh("k"), [#("action", "list")]))
}

fn found(board: Board, id: String) -> Seen {
  let assert Ok(task) = list.find(all(board), fn(task) { task.id == id })
  task
}

fn add(board: Board, title: String) -> String {
  one(ask(board, support.fresh("k"), [#("action", "add"), #("title", title)])).id
}

fn part(board: Board, key: String, whole: String) -> #(Int, String) {
  ask(board, key, [#("action", "add"), #("title", "Part"), #("part_of", whole)])
}

fn act(board: Board, action: String, task: String) -> #(Int, String) {
  ask(board, support.fresh("k"), [#("action", action), #("task", task)])
}

fn refused(code: String, status: Int) -> #(Int, String) {
  #(status, "{\"error\":\"" <> code <> "\"}")
}

fn board_id(board: Board) -> String {
  "person/" <> board.person.id
}

/// The same hub, whose new claims of tasks end after a second.
fn short_leases(board: Board) -> Board {
  Board(..board, context: Context(..board.context, turn_seconds: 1))
}

fn outlive_the_lease() -> Nil {
  process.sleep(1100)
}

fn old_add(board: Board, key: String, whole: String, title: String) -> String {
  let id = "task-" <> shared.digest([board.turn.id, key, whole])
  let assert Ok(tasks.Applied) =
    tasks.create(
      board.context.tasks,
      board_id(board),
      id,
      title,
      "",
      task_assignments.no_review,
      [],
      None,
    )
  id
}

pub fn a_lost_personal_add_before_chat_models_replays_without_a_new_choice_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let id = old_add(board, "lost", "", "Before")
  let request = [#("action", "add"), #("title", "Before")]
  let result = ask(board, "lost", request)
  assert one(result).id == id
  assert ask(board, "lost", request) == result
  assert ask(board, "lost", [#("model", support.model), ..request])
    == refused("idempotency_key_reused", 409)
  assert ask(board, "lost", [#("body", "Changed"), ..request])
    == refused("idempotency_key_reused", 409)
  let assert Ok([card]) = tasks.list(board.context.tasks, board_id(board))
  assert card.model == None
}

pub fn a_pre_upgrade_part_can_finish_its_interrupted_link_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let whole = old_add(board, "old", "", "Whole")
  let id = old_add(board, "part", whole, "Part")
  assert one(part(board, "part", whole)).id == id
  assert found(board, whole).parts == [id]
  assert one(part(board, "part", whole)).id == id
}

fn claim_whole(
  board: Board,
  whole: String,
  session: String,
  seconds: Int,
) -> Int {
  let assert Ok(lease) =
    tasks.claim(
      board.context.tasks,
      board_id(board),
      whole,
      "session/" <> session,
      support.fresh("claim"),
      seconds,
      None,
    )
  lease.claim_no
}

fn interrupted_split(board: Board, seconds: Int) -> #(String, String) {
  let whole = old_add(board, "old", "", "Whole")
  let _ = claim_whole(board, whole, board.session, seconds)
  #(whole, old_add(board, "part", whole, "Part"))
}

fn replay_split(board: Board, whole: String, id: String) -> Nil {
  assert part(board, "new", whole) == refused("model_not_selected", 409)
  let answer = part(board, "part", whole)
  assert one(answer).id == id
  assert part(board, "part", whole) == answer
  let split = found(board, whole)
  assert split.parts == [id]
  assert split.status == "todo"
  let assert Ok([attempt]) =
    task_assignments.attempts(board.context.tasks, board_id(board), whole)
  assert attempt.model == None
}

pub fn retrying_an_old_split_can_release_its_unmodelled_whole_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let #(whole, id) = interrupted_split(board, 300)
  replay_split(board, whole, id)
  assert tasks.release(board.context.tasks, board_id(board), whole, 1)
    == Ok(tasks.Repeated)
}

pub fn an_old_split_can_expire_but_not_use_its_lapsed_claim_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let #(whole, id) = interrupted_split(board, 1)
  outlive_the_lease()
  assert act(board, "done", whole) == refused("model_not_selected", 409)
  replay_split(board, whole, id)
  assert tasks.release(board.context.tasks, board_id(board), whole, 1)
    == Error(tasks.StaleClaim)
}

fn protected_claim(board: Board, whole: String, session: String) -> Nil {
  let store = board.context.tasks
  let personal = board_id(board)
  let next = claim_whole(board, whole, session, 300)
  assert part(board, "part", whole) == refused("not_allowed", 409)
  assert found(board, whole).parts == []
  let assert Ok(_) = tasks.heartbeat(store, personal, whole, next, 300)
  Nil
}

pub fn replaying_an_old_split_cannot_release_a_replacement_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let #(whole, _) = interrupted_split(board, 1)
  outlive_the_lease()
  protected_claim(board, whole, board.session)
}

pub fn an_old_split_cannot_release_another_sessions_claim_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let whole = old_add(board, "old", "", "Whole")
  let _ = old_add(board, "part", whole, "Part")
  protected_claim(board, whole, support.fresh("other-session"))
}

pub fn an_old_split_cannot_release_a_claim_bound_to_another_turn_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let #(whole, _) = interrupted_split(board, 300)
  let run =
    task_threads.Run(
      board_id(board),
      whole,
      1,
      board.session,
      support.fresh("another-turn"),
      board.person.id,
    )
  assert task_threads.bind(database, run) == Ok(True)
  assert part(board, "part", whole) == refused("not_allowed", 409)
  assert found(board, whole).status == "running"
}

pub fn an_old_split_recognises_the_exact_turn_after_an_earlier_attempt_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let store = board.context.tasks
  let personal = board_id(board)
  let whole = old_add(board, "old", "", "Whole")
  let first = claim_whole(board, whole, board.session, 300)
  let assert Ok(_) = tasks.release(store, personal, whole, first)
  let next = claim_whole(board, whole, board.session, 300)
  let run =
    task_threads.Run(
      personal,
      whole,
      next,
      board.session,
      board.turn.id,
      board.person.id,
    )
  assert task_threads.bind(database, run) == Ok(True)
  let id = old_add(board, "part", whole, "Part")
  assert one(part(board, "part", whole)).id == id
  assert found(board, whole).parts == [id]
  assert tasks.release(store, personal, whole, next) == Ok(tasks.Repeated)
}

pub fn an_old_split_cannot_release_a_new_modelled_attempt_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let #(whole, _) = interrupted_split(board, 300)
  let store = board.context.tasks
  let personal = board_id(board)
  let assert Ok(_) = tasks.release(store, personal, whole, 1)
  let assert Ok(_) =
    task_models.choose(database, personal, whole, 1, Some(support.model), "set")
  protected_claim(board, whole, board.session)
}

pub fn a_task_is_added_started_and_done_once_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let request = [#("action", "add"), #("title", "Send"), #("body", "To all")]
  let added = ask(board, "add-1", request)
  let task = one(added)
  assert task == Seen(task.id, "Send", "To all", "ready", [])
  assert ask(board, "add-1", request) == added
  assert all(board) == [task]

  let start = fn() {
    ask(board, "start-1", [#("action", "start"), #("task", task.id)])
  }
  let started = start()
  assert one(started).status == "running"
  assert start() == started
  assert act(board, "start", task.id) == refused("already_running", 409)

  let done = fn() {
    ask(board, "done-1", [#("action", "done"), #("task", task.id)])
  }
  let finished = done()
  assert one(finished).status == "done"
  assert done() == finished
  assert one(act(board, "done", task.id)).status == "done"
  // A list leaves out the body of a closed task.
  assert all(board) == [Seen(..task, status: "done", body: "-")]
}

pub fn the_same_key_with_other_content_is_refused_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let assert #(200, _) =
    ask(board, "add-1", [#("action", "add"), #("title", "One")])
  assert ask(board, "add-1", [#("action", "add"), #("title", "Two")])
    == refused("idempotency_key_reused", 409)
  assert list.length(all(board)) == 1
}

pub fn a_task_is_split_into_parts_that_come_first_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let whole = add(board, "Whole")
  let added = part(board, "part-1", whole)
  let id = one(added).id
  assert one(added).status == "ready"
  assert found(board, whole).status == "todo"
  assert found(board, whole).parts == [id]
  assert part(board, "part-1", whole) == added
  assert list.length(all(board)) == 2

  assert act(board, "done", whole) == refused("unfinished_parts", 409)
  assert act(board, "start", whole) == refused("not_allowed", 409)

  // A ready task is done without a start.
  assert one(act(board, "done", id)).status == "done"
  assert found(board, whole).status == "ready"
  // The repeat after the whole went back to `todo` and on to `ready`.
  assert one(part(board, "part-1", whole)).id == id
  assert one(act(board, "done", whole)).status == "done"
  assert one(part(board, "part-1", whole)).id == id
  assert list.length(all(board)) == 2
}

pub fn a_running_task_is_released_to_be_split_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let whole = add(board, "Whole")
  let assert #(200, _) = act(board, "start", whole)
  let added = part(board, "part-1", whole)
  assert found(board, whole).status == "todo"
  assert part(board, "part-1", whole) == added
}

pub fn a_task_of_an_expired_lease_is_split_and_done_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let split = add(board, "Split")
  let finished = add(board, "Finish")
  let short = short_leases(board)
  let assert #(200, _) = act(short, "start", split)
  let assert #(200, _) = act(short, "start", finished)
  outlive_the_lease()
  let assert #(200, _) = part(board, "part-1", split)
  assert found(board, split).status == "todo"
  assert one(act(board, "done", finished)).status == "done"
}

/// The hub may stop between the steps of a split.
pub fn a_split_is_finished_by_its_repeat_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let whole = add(board, "Whole")
  let assert #(200, _) = act(board, "start", whole)
  let id = one(part(board, "part-1", whole)).id
  // The state before the last step: the part is there and the whole was
  // released, but the link is missing.
  let assert Ok(tasks.Applied) =
    tasks.unlink(
      board.context.tasks,
      board_id: board_id(board),
      parent_id: id,
      child_id: whole,
    )
  let added = part(board, "part-1", whole)
  assert one(added).id == id
  assert found(board, whole).parts == [id]
  assert part(board, "part-1", whole) == added
  assert list.length(all(board)) == 2
}

pub fn a_dropped_part_no_longer_holds_its_whole_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let whole = add(board, "Whole")
  let first = one(part(board, "part-1", whole)).id
  let second = one(part(board, "part-2", whole)).id
  let dropped = act(board, "drop", first)
  assert one(dropped).status == "cancelled"
  assert act(board, "drop", first) == dropped
  assert found(board, whole).parts == [second]
  // The repeat of the add does not link the dropped part again.
  assert one(part(board, "part-1", whole)).id == first
  assert found(board, whole).parts == [second]

  let assert #(200, _) = act(board, "drop", second)
  assert found(board, whole).status == "ready"
  let assert #(200, _) = act(board, "done", whole)
  assert one(part(board, "part-1", whole)).id == first
  assert act(board, "done", first) == refused("not_allowed", 409)
}

/// A list holds only the first hundred open tasks.
pub fn a_dropped_part_of_a_full_board_is_unlinked_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  list.each(list.repeat(Nil, 100), fn(_) {
    let assert Ok(tasks.Applied) =
      tasks.create(
        board.context.tasks,
        board_id: board_id(board),
        task_id: support.fresh("old"),
        title: "Old",
        body: "",
        acceptance: task_assignments.no_review,
        parents: [],
        assignee: option.None,
      )
  })
  let whole = add(board, "Whole")
  let id = one(part(board, "part-1", whole)).id
  let assert #(200, _) = act(board, "drop", id)
  let assert Ok(found) =
    tasks.get(board.context.tasks, board_id: board_id(board), task_id: whole)
  assert found.parents == []
  assert found.status == tasks.Ready
}

pub fn a_repeat_with_another_whole_does_not_share_the_part_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let first = add(board, "First")
  let second = add(board, "Second")
  let added = part(board, "part-1", first)
  let other = one(part(board, "part-1", second))
  assert other.id != one(added).id
  assert found(board, first).parts == [one(added).id]
  assert found(board, second).parts == [other.id]
  assert part(board, "part-1", first) == added
}

pub fn a_done_task_is_not_dropped_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let whole = add(board, "Whole")
  let id = one(part(board, "part-1", whole)).id
  let assert #(200, _) = act(board, "done", id)
  assert act(board, "drop", id) == refused("not_allowed", 409)
  assert found(board, whole).parts == [id]
}

pub fn a_refused_call_changes_nothing_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let closed = add(board, "Closed")
  let assert #(200, _) = act(board, "done", closed)
  let before = all(board)
  let key = fn() { support.fresh("k") }
  assert part(board, key(), closed) == refused("not_allowed", 409)
  assert part(board, key(), "task-missing") == refused("unknown_task", 404)
  assert part(board, key(), "a task") == refused("invalid_part_of", 422)
  assert ask(board, key(), [#("action", "add")])
    == refused("invalid_title", 422)
  assert ask(board, key(), [#("action", "start")])
    == refused("invalid_task", 422)
  assert act(board, "start", "a task") == refused("invalid_task", 422)
  assert act(board, "done", "task-missing") == refused("unknown_task", 404)
  assert act(board, "block", closed) == refused("invalid_action", 422)
  assert ask(board, key(), []) == refused("invalid_body", 422)
  assert all(board) == before
}

pub fn another_person_sees_nothing_of_a_board_test() -> Nil {
  use database <- support.with_database
  let first = board(database)
  let second = board(database)
  let secret = add(first, "Secret")
  assert all(second) == []
  list.each(["start", "done", "drop"], fn(action) {
    assert act(second, action, secret) == refused("unknown_task", 404)
  })
  assert part(second, "part-1", secret) == refused("unknown_task", 404)
  assert found(first, secret).status == "ready"

  // The route of a person shows their own board and takes no other.
  let local = support.claimed(first.context, support.fresh("s"))
  let mine = add(Board(..first, turn: local), "Mine")
  let read = fn(path) {
    simulate.request(http.Get, path)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> support.send(first.context, _)
  }
  let answer = read("/api/v1/board?board_id=person/" <> first.person.id)
  assert list.any(many(answer), fn(task) { task.id == mine })
  assert !string.contains(answer.1, secret)
  assert support.send(
      first.context,
      simulate.request(http.Get, "/api/v1/board"),
    )
    == refused("unauthorized", 401)
}

pub fn an_unknown_owner_is_asked_for_again_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let conversations =
    context.Conversations(..board.context.conversations, right: fn(_) {
      Error(rights.TryAgain)
    })
  let away = Board(..board, context: Context(..board.context, conversations:))
  assert ask(away, "add-1", [#("action", "add"), #("title", "Task")])
    == refused("try_again", 503)
  assert all(board) == []
}

pub fn a_later_turn_continues_from_the_board_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let left = add(board, "Left running")
  let finished = add(board, "Finished")
  let assert #(200, _) = act(board, "start", left)
  let assert #(200, _) = act(board, "done", finished)
  let assert #(200, _) =
    support.call(board.context, board.turn, board.turn.token, "fail", "f", [
      #("code", json.string("engine_died")),
    ])
  let later =
    Board(..board, turn: next_turn(board.context, board.person, board.session))
  assert found(later, left).status == "running"
  assert found(later, finished).status == "done"
  assert one(act(later, "done", finished)).status == "done"
  assert one(act(later, "done", left)).status == "done"
}

pub fn a_program_with_a_key_of_a_person_gets_no_board_test() -> Nil {
  use database <- support.with_database
  let board = board(database)
  let key = key_support.key(board.context, board.person.id)
  let turn = key_support.asked(board.context, key, "orders")
  assert ask(Board(..board, turn:), "list", [#("action", "list")])
    == #(403, "{\"error\":\"tool_denied\"}")
  // The person still has the board.
  let assert #(200, _) = ask(board, "own", [#("action", "list")])
  key_support.revoke(board.context, key)
}
