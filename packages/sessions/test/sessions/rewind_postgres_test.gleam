import gleam/list
import gleam/option.{None, Some}
import pog
import session_rewind
import sessions
import sessions/support

fn done(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  session_id: String,
  question: String,
  answer: String,
) -> #(Int, String) {
  let sequence = support.message(messages, session_id, question)
  let turn_id = support.open_turn(turns, session_id, sequence)
  let assert Ok(sessions.Claimed(turn_id: claimed, ..)) =
    sessions.claim_turn(
      turns,
      support.fresh("worker"),
      60,
      sessions.without_sandboxes,
    )
  assert claimed == turn_id
  let assert Ok(sessions.Completed) =
    sessions.complete_turn(turns, turn_id, 1, answer, "")
  #(sequence, turn_id)
}

fn seen(database: pog.Connection, turn_id: String) -> List(List(String)) {
  let assert Ok(conversation) = sessions.prior_exchanges(database, turn_id)
  list.map(conversation.exchanges, fn(exchange) { exchange.1 })
}

pub fn undo_hides_the_last_exchange_from_the_agent_and_keeps_it_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let id = support.fresh("undo")
  let _ = done(turns, messages, id, "one", "1")
  let _ = done(turns, messages, id, "two", "2")
  let key = support.fresh("key")

  assert session_rewind.undo(database, id, key)
    == Ok(session_rewind.Undone("two"))
  // The same command again takes nothing more.
  assert session_rewind.undo(database, id, key)
    == Ok(session_rewind.Undone("two"))
  let assert Ok(entries) = sessions.read_session(turns, id)
  assert list.length(entries) == 2
  let #(_, next) = done(turns, messages, id, "three", "3")
  assert seen(database, next) == [["one"]]
}

pub fn a_restored_undo_is_visible_again_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let id = support.fresh("restore")
  let _ = done(turns, messages, id, "one", "1")
  let key = support.fresh("key")
  assert session_rewind.undo(database, id, key)
    == Ok(session_rewind.Undone("one"))

  assert session_rewind.restore(database, id, key) == Ok(Nil)

  let #(_, next) = done(turns, messages, id, "two", "2")
  assert seen(database, next) == [["one"]]
}

pub fn a_running_turn_or_a_waiting_message_refuses_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let id = support.fresh("busy")
  let _ = done(turns, messages, id, "one", "1")
  let sequence = support.message(messages, id, "waiting")
  assert session_rewind.undo(database, id, support.fresh("key"))
    == Ok(session_rewind.UndoBusy)
  assert session_rewind.compact(database, id)
    == Ok(session_rewind.CompactionBusy)
  let turn_id = support.open_turn(turns, id, sequence)
  assert session_rewind.undo(database, id, support.fresh("key"))
    == Ok(session_rewind.UndoBusy)
  let assert Ok(_) = sessions.stop_turn(turns, id, turn_id)
  Nil
}

pub fn an_unknown_conversation_has_nothing_to_take_back_test() -> Nil {
  use _, _, database <- support.with_turns
  let id = support.fresh("absent")
  assert session_rewind.undo(database, id, support.fresh("key"))
    == Ok(session_rewind.NothingToUndo)
  assert session_rewind.compact(database, id)
    == Ok(session_rewind.NothingToCompact)
}

pub fn compact_asks_the_next_turn_for_a_summary_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let id = support.fresh("compact")
  let _ = done(turns, messages, id, "one", "1")
  let #(second, _) = done(turns, messages, id, "two", "2")
  assert session_rewind.compact(database, id)
    == Ok(session_rewind.CompactionAsked)

  let #(_, next) = done(turns, messages, id, "three", "3")
  let assert Ok(before) = sessions.prior_exchanges(database, next)
  assert before.compact == Some(second)
  let other = support.fresh("plain")
  let _ = done(turns, messages, other, "one", "1")
  let #(_, after) = done(turns, messages, other, "two", "2")
  let assert Ok(plain) = sessions.prior_exchanges(database, after)
  assert plain.compact == None
}

/// The person asked to shorten the conversation, then took the last exchange
/// back: what is left is still to be shortened.
pub fn an_undo_after_compact_keeps_the_request_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let id = support.fresh("compact-undo")
  let #(first, _) = done(turns, messages, id, "one", "1")
  let _ = done(turns, messages, id, "two", "2")
  assert session_rewind.compact(database, id)
    == Ok(session_rewind.CompactionAsked)
  assert session_rewind.undo(database, id, support.fresh("key"))
    == Ok(session_rewind.Undone("two"))
  let #(_, next) = done(turns, messages, id, "three", "3")
  let assert Ok(left) = sessions.prior_exchanges(database, next)
  assert left.compact == Some(first)
}

/// The turn that wrote the summary is taken back, the summary stays.
pub fn a_summarised_conversation_has_nothing_to_compact_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let id = support.fresh("compacted")
  let #(first, _) = done(turns, messages, id, "one", "1")
  let sequence = support.message(messages, id, "two")
  let writer = support.open_turn(turns, id, sequence)
  let assert Ok(sessions.Claimed(turn_id: claimed, ..)) =
    sessions.claim_turn(
      turns,
      support.fresh("worker"),
      60,
      sessions.without_sandboxes,
    )
  assert claimed == writer
  assert sessions.save_summary(database, writer, "summary", first, "one was 1")
    == Ok(Nil)
  let assert Ok(sessions.Completed) =
    sessions.complete_turn(turns, writer, 1, "2", "")
  assert session_rewind.undo(database, id, support.fresh("key"))
    == Ok(session_rewind.Undone("two"))
  assert session_rewind.compact(database, id)
    == Ok(session_rewind.NothingToCompact)
}

/// Asks for a summary of the first two exchanges and starts the next turn.
fn asked(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  database: pog.Connection,
  id: String,
) -> #(Int, String) {
  let _ = done(turns, messages, id, "one", "1")
  let #(second, _) = done(turns, messages, id, "two", "2")
  assert session_rewind.compact(database, id)
    == Ok(session_rewind.CompactionAsked)
  let sequence = support.message(messages, id, "three")
  let writer = support.open_turn(turns, id, sequence)
  let assert Ok(sessions.Claimed(turn_id: claimed, ..)) =
    sessions.claim_turn(
      turns,
      support.fresh("worker"),
      60,
      sessions.without_sandboxes,
    )
  assert claimed == writer
  #(second, writer)
}

/// Undo of the exchange that the summary ends with hides the summary, but the
/// person did not ask for another one.
pub fn a_fulfilled_request_does_not_come_back_after_undo_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let id = support.fresh("fulfilled")
  let #(second, writer) = asked(turns, messages, database, id)
  assert sessions.save_summary(database, writer, "summary", second, "short")
    == Ok(Nil)
  let assert Ok(sessions.Completed) =
    sessions.complete_turn(turns, writer, 1, "3", "")
  assert session_rewind.undo(database, id, support.fresh("key"))
    == Ok(session_rewind.Undone("three"))
  assert session_rewind.undo(database, id, support.fresh("key"))
    == Ok(session_rewind.Undone("two"))

  let #(_, next) = done(turns, messages, id, "four", "4")
  assert seen(database, next) == [["one"]]
  let assert Ok(left) = sessions.prior_exchanges(database, next)
  assert left.compact == None
}

/// Later turns do not see the summary of a failed turn, so the request stays.
/// A summary that ends before the exchange asked for does not meet it either.
pub fn an_unpublished_or_shorter_summary_keeps_the_request_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let id = support.fresh("unpublished")
  let #(second, writer) = asked(turns, messages, database, id)
  assert sessions.save_summary(database, writer, "summary", second, "short")
    == Ok(Nil)
  assert sessions.fail_turn(turns, writer, 1, "failed")
    == Ok(sessions.TurnFailed)
  let #(_, next) = done(turns, messages, id, "four", "4")
  let assert Ok(left) = sessions.prior_exchanges(database, next)
  assert left.compact == Some(second)

  let id = support.fresh("shorter")
  let #(second, writer) = asked(turns, messages, database, id)
  assert sessions.save_summary(database, writer, "summary", second - 1, "short")
    == Ok(Nil)
  let assert Ok(sessions.Completed) =
    sessions.complete_turn(turns, writer, 1, "3", "")
  let #(_, next) = done(turns, messages, id, "four", "4")
  let assert Ok(left) = sessions.prior_exchanges(database, next)
  assert left.compact == Some(second)
}
