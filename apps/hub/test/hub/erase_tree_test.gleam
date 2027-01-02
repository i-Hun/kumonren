//// Erasing a conversation whose helpers have helpers of their own.

import audit
import erasure
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/string
import hub/api_session_support as browser
import hub/context.{Context}
import hub/delegation_support as turns
import hub/erase
import hub/erase_test
import hub/openapi_broken as broken
import hub/quiet_conversations
import hub/sql
import hub/stuck_support.{type Owner} as board
import hub/support.{type Turn}
import hub/team_board/personal
import hub/team_board/settle
import pog
import sessions
import storage
import tasks
import wisp/simulate

/// A chat of an owner, the helper of its turn, and the helper of that helper.
type Tree {
  Tree(
    owner: Owner,
    database: pog.Connection,
    marker: String,
    chat: String,
    root: Turn,
    middle: Turn,
    leaf: Turn,
  )
}

/// Each level says the marker in its opening, its card and its journal.
fn with_tree(run: fn(Tree) -> Nil) -> Nil {
  use owner <- board.with_newcomer
  let context = owner.context
  let request =
    browser.ask(owner.browser, http.Put, "/api/v1/autonomy/delegation")
    |> browser.with_key(owner.browser.form_key)
    |> simulate.json_body(json.object([#("max_depth", json.int(2))]))
  assert support.send(context, request) == #(204, "")
  // Letters and digits only, so that no table stores it escaped.
  let marker = support.fresh("treemarker") |> string.replace("-", "x")
  let #(_, root) = board.chat(owner)
  let middle = helper(owner, root, marker <> "middle")
  let leaf = helper(owner, middle, marker <> "leaf")
  run(Tree(
    owner:,
    database: context.database,
    marker:,
    chat: conversation_of(context.database, root),
    root:,
    middle:,
    leaf:,
  ))
}

fn helper(owner: Owner, lead: Turn, text: String) -> Turn {
  let _ = turns.background(owner.context, lead, "split", turns.part(text, ""))
  let #(turn, _) = turns.take(owner.context, text)
  let note =
    json.object([
      #("kind", json.string("user")),
      #("text", json.string(text <> " asked")),
    ])
  let assert #(200, _) =
    support.call(owner.context, turn, turn.token, "events", "e-1", [
      #("events", json.preprocessed_array([note])),
    ])
  turn
}

fn conversation_of(database: pog.Connection, turn: Turn) -> String {
  let assert Ok(pog.Returned(rows: [id], ..)) =
    pog.query("select session_id from sessions.turn where turn_id = $1")
    |> pog.parameter(pog.text(turn.id))
    |> pog.returning(decode.at([0], decode.string))
    |> pog.execute(database)
  id
}

/// The deepest helper answers. Those above it end without reading that.
fn finished(tree: Tree) -> Nil {
  turns.finish(tree.owner.context, tree.leaf, tree.marker <> " answer")
  stopped(tree, tree.middle)
  stopped(tree, tree.root)
}

fn stopped(tree: Tree, turn: Turn) -> Nil {
  let turns = tree.owner.context.turns
  let session_id = conversation_of(tree.database, turn)
  let assert Ok(_) = sessions.stop_turn(turns, session_id:, turn_id: turn.id)
  let assert Ok(_) = sessions.confirm_stop(turns, turn.id, 1)
  Nil
}

fn remove(tree: Tree) -> Result(Nil, erase.Failure) {
  let turns = tree.owner.context.turns
  erase.conversation(tree.database, turns, tree.chat, by: audit.Installation)
}

fn left(tree: Tree) -> List(String) {
  erase_test.holding(tree.database, tree.marker)
}

pub fn a_deleted_conversation_takes_the_helpers_of_its_helpers_test() -> Nil {
  use tree <- with_tree
  finished(tree)
  let before = left(tree)
  list.each(
    ["delegation.part", "history.event", "sessions.message", "tasks.task"],
    fn(table) {
      assert list.contains(before, table)
    },
  )
  assert list.contains(before, "sessions.answer")
  assert remove(tree) == Ok(Nil)
  assert left(tree) == []
  // A repeat finds nothing more to do.
  assert remove(tree) == Ok(Nil)
}

pub fn the_deepest_running_turn_is_stopped_before_anything_goes_test() -> Nil {
  use tree <- with_tree
  let context = tree.owner.context
  turns.finish(context, tree.middle, tree.marker <> " answer")
  stopped(tree, tree.root)
  let before = left(tree)
  assert remove(tree) == Error(erase.Busy)
  assert left(tree) == before
  // Its engine hears of the stop and confirms it.
  assert sessions.confirm_stop(context.turns, tree.leaf.id, 1)
    == Ok(sessions.StopConfirmed)
  assert remove(tree) == Ok(Nil)
  assert left(tree) == []
}

pub fn a_restored_copy_loses_the_helpers_of_a_helper_again_test() -> Nil {
  use tree <- with_tree
  finished(tree)
  let later = erasure.Tombstone(erasure.Conversation(tree.chat), 1)
  let assert Ok(1) = erase.again(tree.database, [later])
  assert left(tree) == []
}

pub fn an_erased_person_leaves_no_helper_of_a_helper_test() -> Nil {
  use tree <- with_tree
  finished(tree)
  let turns = tree.owner.context.turns
  let assert Ok(_) =
    erase.person(tree.database, turns, tree.owner.id, by: audit.Installation)
  assert left(tree) == []
}

/// Only the chat is old. What it led to goes with it.
pub fn a_conversation_past_its_period_takes_the_whole_tree_test() -> Nil {
  use tree <- with_tree
  finished(tree)
  let assert Ok(_) =
    pog.query(
      "with messages as (
         update sessions.message set created_at = now() - interval '900 days'
         where session_id = $1
       ),
       turns as (
         update sessions.turn set finished_at = now() - interval '900 days'
         where session_id = $1
       )
       update sessions.session set created_at = now() - interval '900 days'
       where session_id = $1",
    )
    |> pog.parameter(pog.text(tree.chat))
    |> pog.execute(tree.database)
  let assert Ok(_) =
    quiet_conversations.erase(
      tree.database,
      days: 800,
      for_ms: quiet_conversations.run_ms,
    )
  assert left(tree) == []
}

/// A part that failed, whose owner put its card back to work while the chat
/// was there. The turn of the chat is over.
fn with_returned(run: fn(Tree, String) -> Nil) -> Nil {
  use owner <- board.with_newcomer
  let context = owner.context
  let marker = support.fresh("againmarker") |> string.replace("-", "x")
  let #(_, root) = board.chat(owner)
  let #(card, _) =
    turns.background(context, root, "split", turns.part(marker, ""))
  let #(part, _) = turns.take(context, marker)
  let chat = conversation_of(context.database, root)
  let tree =
    Tree(
      owner:,
      database: context.database,
      marker:,
      chat:,
      root:,
      middle: part,
      leaf: part,
    )
  let assert #(200, _) =
    support.call(context, part, part.token, "fail", "fail", [
      #("code", json.string("engine_failed")),
    ])
  settle.pass(context)
  let assert Ok(_) =
    tasks.unblock(context.tasks, "person/" <> owner.id, card, 1)
  stopped(tree, root)
  run(tree, card)
}

/// The run of the owner has a conversation of its own, with the work of the
/// part, and may split that work again.
pub fn a_part_that_ran_again_goes_with_the_conversation_of_its_lead_test() -> Nil {
  use tree, card <- with_returned
  let context = tree.owner.context
  personal.dispatch(context)
  let #(again, _) = turns.take(context, tree.marker)
  let below = helper(tree.owner, again, tree.marker <> "below")
  turns.finish(context, below, tree.marker <> " answer")
  let before = left(tree)
  assert remove(tree) == Error(erase.Busy)
  assert left(tree) == before
  assert sessions.confirm_stop(context.turns, again.id, 1)
    == Ok(sessions.StopConfirmed)
  assert remove(tree) == Ok(Nil)
  assert left(tree) == []
  settle.pass(context)
  assert board.card(tree.owner, card).status == tasks.Blocked
  assert remove(tree) == Ok(Nil)
}

/// There is no work left in the card.
pub fn an_erased_part_does_not_run_again_test() -> Nil {
  use tree, card <- with_returned
  assert remove(tree) == Ok(Nil)
  personal.dispatch(tree.owner.context)
  let card = board.card(tree.owner, card)
  assert #(card.status, card.claim_no) == #(tasks.Ready, 1)
}

/// A run that took the text of its card, and sends it after the erasure or not
/// at all.
pub fn a_run_that_was_not_sent_before_the_erasure_never_is_test() -> Nil {
  use late <- list.each([True, False])
  use tree, card <- with_returned
  let context = tree.owner.context
  personal.dispatch(
    Context(
      ..context,
      accept_with_choice: fn(session, name, text, sandbox, choice) {
        assert string.contains(text, tree.marker)
        assert remove(tree) == Ok(Nil)
        case late {
          True ->
            context.accept_with_choice(session, name, text, sandbox, choice)
          False -> Error(sessions.TryAgain)
        }
      },
    ),
  )
  personal.dispatch(context)
  let card = board.card(tree.owner, card)
  assert #(card.status, card.claim_no) == #(tasks.Ready, 2)
  assert left(tree) == []
}

/// The erasure waits for the card while a run of it begins.
pub fn a_run_that_begins_during_the_erasure_is_not_left_behind_test() -> Nil {
  use tree, card <- with_returned
  use other <- support.with_database
  personal.dispatch(broken.accept_fails(tree.owner.context, sessions.TryAgain))
  let done = process.new_subject()
  let assert Ok(Nil) = {
    use tx <- storage.transaction(other, fn(failure) { failure })
    let assert Ok(_) =
      pog.query(
        "with held as (update tasks.task set lease_until = lease_until where task_id = $1)
         insert into tasks.thread_run (task_id, claim_no, session_id, turn_id, starter)
         values ($1, 2, $2, $2, $3)",
      )
      |> pog.parameter(pog.text(card))
      |> pog.parameter(pog.text(support.fresh("began")))
      |> pog.parameter(pog.text(tree.owner.id))
      |> pog.execute(tx)
    process.spawn(fn() { process.send(done, remove(tree)) })
    await_erasure(tx, done, 200)
    Ok(Nil)
  }
  let assert Ok(answer) = process.receive(done, within: 3000)
  assert answer == Error(erase.Busy)
  assert left(tree) != []
  assert remove(tree) == Ok(Nil)
  assert left(tree) == []
}

fn await_erasure(
  tx: pog.Connection,
  done: process.Subject(Result(Nil, erase.Failure)),
  attempts: Int,
) -> Nil {
  let assert True = attempts > 0
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [_, ..] -> Nil
    [] -> {
      let assert Error(Nil) = process.receive(done, within: 10)
      await_erasure(tx, done, attempts - 1)
    }
  }
}
