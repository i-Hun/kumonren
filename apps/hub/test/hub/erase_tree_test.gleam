//// Erasing a conversation whose helpers have helpers of their own.

import audit
import erasure
import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/list
import gleam/string
import hub/api_session_support as browser
import hub/delegation_support as turns
import hub/erase
import hub/erase_test
import hub/stuck_support.{type Owner} as board
import hub/support.{type Turn}
import pog
import sessions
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
  let assert Ok(_) = erase.quiet_conversations(tree.database, days: 800)
  assert left(tree) == []
}
