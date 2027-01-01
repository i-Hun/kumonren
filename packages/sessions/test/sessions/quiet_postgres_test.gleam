//// Which conversations have been quiet for so long that they may go.

import gleam/list
import gleam/option
import gleam/string
import pog
import session_erasure
import sessions
import sessions/support

fn age(
  database: pog.Connection,
  change: String,
  session_id: String,
  days: Int,
) -> Nil {
  let assert Ok(_) =
    pog.query(
      "update sessions." <> change <> " = now() - $2::int * interval '1 day'
       where session_id = $1",
    )
    |> pog.parameter(pog.text(session_id))
    |> pog.parameter(pog.int(days))
    |> pog.execute(database)
  Nil
}

/// A conversation that began 900 days ago and had two messages and an answer.
fn old(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  database: pog.Connection,
  session_id: String,
) -> Nil {
  let first = support.message(messages, session_id, "One")
  let turn_id = support.open_turn(turns, session_id, first)
  let _ = support.message(messages, session_id, "Two")
  let assert Ok(_) = sessions.stop_turn(turns, session_id:, turn_id:)
  let assert Ok(entries) = sessions.read_session(turns, session_id:)
  stop_rest(turns, session_id, entries)
  age(database, "session set created_at", session_id, 900)
  age(database, "message set created_at", session_id, 900)
  age(database, "turn set finished_at", session_id, 900)
}

fn stop_rest(
  turns: sessions.TurnStore,
  session_id: String,
  entries: List(sessions.Entry),
) -> Nil {
  use entry <- list.each(entries)
  use turn_id <- list.each(case entry.turn {
    option.Some(turn) -> [turn.turn_id]
    option.None -> []
  })
  let assert Ok(_) = sessions.stop_turn(turns, session_id:, turn_id:)
}

fn quiet(database: pog.Connection) -> List(String) {
  let assert Ok(found) =
    session_erasure.quiet(database, older_than_days: 800, limit: 1_000_000)
  found
}

pub fn the_latest_message_or_answer_decides_wherever_it_stands_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let assert [all, began, last, earlier, answer] = support.ids("quiet", 5)
  let conversations = [all, began, last, earlier, answer]
  list.each(conversations, old(turns, messages, database, _))
  assert list.filter(quiet(database), list.contains(conversations, _))
    == list.sort(conversations, string.compare)

  age(database, "session set created_at", began, 10)
  age(database, "message set created_at", last, 10)
  age(database, "message set created_at", earlier, 10)
  age(database, "turn set finished_at", answer, 10)
  let assert Ok(_) =
    pog.query(
      "update sessions.message set created_at = now() - interval '900 days'
       where (session_id = $1 and sequence = 1)
          or (session_id = $2 and sequence = 2)",
    )
    |> pog.parameter(pog.text(last))
    |> pog.parameter(pog.text(earlier))
    |> pog.execute(database)
  assert list.filter(quiet(database), list.contains(conversations, _)) == [all]
}

pub fn a_conversation_without_messages_is_as_old_as_it_is_test() -> Nil {
  use _, messages, database <- support.with_turns
  let assert [empty, young] = support.ids("quiet", 2)
  let empty_it = fn(session_id) {
    support.message(messages, session_id, "One")
    let assert Ok(_) =
      pog.query("delete from sessions.message where session_id = $1")
      |> pog.parameter(pog.text(session_id))
      |> pog.execute(database)
    Nil
  }
  list.each([empty, young], empty_it)
  age(database, "session set created_at", empty, 900)
  let found = quiet(database)
  assert list.contains(found, empty)
  assert !list.contains(found, young)
}

pub fn a_running_turn_keeps_an_old_conversation_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let assert [id] = support.ids("quiet", 1)
  let turn_id =
    support.open_turn(turns, id, support.message(messages, id, "One"))
  age(database, "session set created_at", id, 900)
  age(database, "message set created_at", id, 900)
  assert !list.contains(quiet(database), id)
  let assert Ok(_) = sessions.stop_turn(turns, session_id: id, turn_id:)
  age(database, "turn set finished_at", id, 900)
  assert list.contains(quiet(database), id)
}
