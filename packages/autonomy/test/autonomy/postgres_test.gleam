//// The module through its public file on a real PostgreSQL with every
//// migration applied.

import autonomy/sql
import autonomy_ceiling
import autonomy_store.{InvalidTool, Locked, QuoteTooLong, TooManyTools}
import envoy
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import person_autonomy.{
  type Settings, AgentDecides, AskAboutAll, AskMe, Chosen, Conversation, Final,
  Full, Grow, Limited, Machine, ReadOnly, ReversibleOnly, Review, Settings,
  Stuck, Unlimited, Yolo,
}
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh(prefix: String) -> String {
  prefix <> "-" <> int.to_string(int.random(1_000_000_000))
}

fn write(
  database: pog.Connection,
  run: fn(pog.Connection) -> Result(value, autonomy_store.Refusal),
) -> Result(value, autonomy_store.Refusal) {
  storage.transaction(database, autonomy_store.NotStored, run)
}

fn settings(database: pog.Connection, person: String) -> Settings {
  let assert Ok(settings) = autonomy_store.settings(database, person:)
  settings
}

fn set(
  database: pog.Connection,
  person: String,
  aspect: person_autonomy.Aspect,
  value: person_autonomy.Value,
) -> Result(Nil, autonomy_store.Refusal) {
  write(database, autonomy_store.set_aspect(
    _,
    person:,
    level: Unlimited,
    aspect:,
    value:,
  ))
}

fn tool(
  database: pog.Connection,
  person: String,
  tool: String,
  value: Option(person_autonomy.Value),
) -> Result(Nil, autonomy_store.Refusal) {
  write(database, autonomy_store.set_tool(_, person:, tool:, value:))
}

fn mode(
  database: pog.Connection,
  person: String,
  mode: person_autonomy.Mode,
) -> Result(Nil, autonomy_store.Refusal) {
  write(database, autonomy_store.choose_mode(_, person:, mode:))
}

fn untouched(mode: person_autonomy.Mode) -> Settings {
  Settings(mode:, changes: dict.new(), tools: dict.new())
}

pub fn a_person_who_chose_nothing_is_in_the_full_mode_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  assert settings(database, person) == untouched(Full)
  // The lock of another write, or a question set by hand, is no choice.
  let assert Ok(Nil) = autonomy_store.lock(database, person:)
  assert settings(database, person) == untouched(Full)
  let assert Ok(Nil) = set(database, person, Stuck, AskMe)
  assert settings(database, person).mode == Full
}

pub fn each_mode_is_kept_and_can_be_left_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  list.each([Limited, Yolo, Full, Limited], fn(chosen) {
    let assert Ok(Nil) = mode(database, person, chosen)
    assert settings(database, person) == untouched(chosen)
  })
}

pub fn only_differences_stay_and_another_mode_keeps_what_asks_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  let assert Ok(Nil) = mode(database, person, Limited)
  let assert Ok(Nil) = set(database, person, Stuck, AgentDecides)
  let assert Ok(Nil) = set(database, person, Grow, AskMe)
  let assert Ok(Nil) = set(database, person, Grow, AgentDecides)
  let assert Ok(Nil) = tool(database, person, "a/b", Some(AskMe))
  let saved = settings(database, person)
  assert saved
    == Settings(
      Limited,
      dict.from_list([#(Stuck, AgentDecides)]),
      dict.from_list([#("a/b", AskMe)]),
    )
  // The mode in use changes nothing.
  let assert Ok(Nil) = mode(database, person, Limited)
  assert settings(database, person) == saved
  let assert Ok(Nil) = mode(database, person, Yolo)
  assert settings(database, person)
    == Settings(Yolo, dict.new(), dict.from_list([#("a/b", AskMe)]))
}

pub fn choosing_the_implicit_default_keeps_overrides_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  let assert Ok(Nil) = set(database, person, Stuck, AskMe)
  let assert Ok(Nil) = tool(database, person, "a/b", Some(AskMe))
  let assert Ok(Nil) = mode(database, person, Full)
  assert settings(database, person)
    == Settings(
      Full,
      dict.from_list([#(Stuck, AskMe)]),
      dict.from_list([#("a/b", AskMe)]),
    )
}

pub fn lowering_the_mode_keeps_personal_choices_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  let session_id = fresh("s")
  let conversation = Conversation(Chosen(Limited), None)
  let assert Ok(Nil) = mode(database, person, Yolo)
  let assert Ok(Nil) = set(database, person, Stuck, AskMe)
  let assert Ok(Nil) = tool(database, person, "a/b", Some(AskMe))
  let assert Ok(Nil) =
    write(database, autonomy_store.set_conversation(
      _,
      person:,
      session_id:,
      value: Some(conversation),
    ))
  let assert Ok(Nil) =
    write(database, autonomy_store.lower(_, person:, mode: Full))
  assert settings(database, person)
    == Settings(
      Full,
      dict.from_list([#(Stuck, AskMe)]),
      dict.from_list([#("a/b", AskMe)]),
    )
  assert autonomy_store.conversation(database, session_id:)
    == Ok(Some(conversation))
}

pub fn an_explicit_ask_remains_a_personal_choice_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  let asks = [Review, Final, Machine]
  let assert Ok(Nil) = mode(database, person, Limited)
  list.each(asks, fn(aspect) {
    let assert Ok(Nil) = set(database, person, aspect, AskMe)
  })
  let saved = settings(database, person)
  assert saved.changes
    == dict.from_list(list.map(asks, fn(aspect) { #(aspect, AskMe) }))
  let resolved = person_autonomy.resolve(Unlimited, saved, None)
  assert list.contains(resolved.explicit_asks, Review)
  assert list.contains(resolved.explicit_asks, Final)
  let assert Ok(Nil) = write(database, autonomy_store.reset(_, person:))
  assert settings(database, person) == untouched(Limited)
}

pub fn changes_are_undone_and_a_tool_rule_is_removed_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  let assert Ok(Nil) = set(database, person, Stuck, AgentDecides)
  let assert Ok(Nil) = tool(database, person, "a/b", Some(AskMe))
  let assert Ok(Nil) = tool(database, person, "a/b", Some(AgentDecides))
  let assert Ok(Nil) = write(database, autonomy_store.reset(_, person:))
  assert settings(database, person)
    == Settings(Full, dict.new(), dict.from_list([#("a/b", AgentDecides)]))
  let assert Ok(Nil) = tool(database, person, "a/b", None)
  assert settings(database, person) == untouched(Full)
}

pub fn what_the_company_locks_cannot_be_set_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  assert write(database, autonomy_store.set_aspect(
      _,
      person:,
      level: ReversibleOnly,
      aspect: Final,
      value: AgentDecides,
    ))
    == Error(Locked)
  assert settings(database, person) == untouched(Full)
}

pub fn a_tool_rule_has_a_bounded_name_and_count_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  list.each(
    [
      "",
      "a",
      "/b",
      "a/",
      "a b/c",
      "a/\u{0000}",
      "a/" <> string.repeat("b", 199),
    ],
    fn(name) {
      assert tool(database, person, name, Some(AskMe)) == Error(InvalidTool)
    },
  )
  list.repeat(Nil, autonomy_store.max_tools)
  |> list.index_map(fn(_, index) {
    let assert Ok(Nil) =
      tool(database, person, "a/" <> int.to_string(index), Some(AskMe))
  })
  assert tool(database, person, "a/more", Some(AskMe)) == Error(TooManyTools)
  // A rule that is there may still change.
  assert tool(database, person, "a/0", Some(AgentDecides)) == Ok(Nil)
  let tools = settings(database, person).tools
  assert dict.has_key(tools, "a/more") == False
  assert dict.get(tools, "a/0") == Ok(AgentDecides)
}

pub fn a_mode_change_only_clears_unknown_aspects_that_grant_freedom_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  let assert Ok(_) = sql.insert_unknown_aspects(database, person)
  assert autonomy_store.settings_snapshot(database, person:)
    == Ok(autonomy_store.SettingsSnapshot(untouched(Full), True))
  let assert Ok(Nil) = mode(database, person, Yolo)
  assert autonomy_store.settings_snapshot(database, person:)
    == Ok(autonomy_store.SettingsSnapshot(untouched(Yolo), False))
  let assert Ok(stored) = sql.stored_aspects(database, person)
  assert stored.rows == [sql.StoredAspectsRow("future-ask-aspect", "ask")]
}

pub fn a_conversation_has_its_own_mode_until_it_is_cleared_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  let session_id = fresh("s")
  let put = fn(value) {
    write(database, autonomy_store.set_conversation(
      _,
      person:,
      session_id:,
      value:,
    ))
  }
  let read = fn() {
    let assert Ok(found) = autonomy_store.conversation(database, session_id:)
    found
  }
  assert read() == None
  let chosen = Conversation(Chosen(Yolo), Some("Solve it yourself."))
  let assert Ok(Nil) = put(Some(chosen))
  assert read() == Some(chosen)
  let assert Ok(Nil) = put(Some(Conversation(AskAboutAll, None)))
  assert read() == Some(Conversation(AskAboutAll, None))
  assert put(Some(Conversation(AskAboutAll, Some(string.repeat("x", 501)))))
    == Error(QuoteTooLong)
  let assert Ok(Nil) = put(None)
  assert read() == None
}

pub fn erasure_removes_the_rows_of_a_session_and_of_a_person_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  let other = fresh("p")
  let first = fresh("s")
  let second = fresh("s")
  let kept = Conversation(Chosen(Limited), None)
  list.each(
    [#(person, first), #(person, second), #(other, fresh("s"))],
    fn(one) {
      let assert Ok(Nil) =
        write(database, autonomy_store.set_conversation(
          _,
          person: one.0,
          session_id: one.1,
          value: Some(kept),
        ))
    },
  )
  let assert Ok(Nil) = set(database, person, Stuck, AgentDecides)
  let assert Ok(Nil) = tool(database, person, "a/b", Some(AskMe))
  let assert Ok(Nil) = mode(database, other, Yolo)
  let assert Ok(Nil) = autonomy_store.erase_sessions(database, [first])
  assert autonomy_store.conversation(database, session_id: first) == Ok(None)
  assert autonomy_store.conversation(database, session_id: second)
    == Ok(Some(kept))
  let assert Ok(Nil) = autonomy_store.erase_person(database, person:)
  assert autonomy_store.conversation(database, session_id: second) == Ok(None)
  assert settings(database, person) == untouched(Full)
  assert settings(database, other) == untouched(Yolo)
}

pub fn of_two_rules_at_once_only_the_last_free_one_is_kept_test() -> Nil {
  use database <- with_db
  let person = fresh("p")
  list.repeat(Nil, autonomy_store.max_tools - 1)
  |> list.index_map(fn(_, index) {
    let assert Ok(Nil) =
      tool(database, person, "a/" <> int.to_string(index), Some(AskMe))
  })
  let answers = process.new_subject()
  list.each(["b/left", "b/right"], fn(name) {
    process.spawn(fn() {
      let answer =
        write(database, fn(transaction) {
          let answer =
            autonomy_store.set_tool(
              transaction,
              person:,
              tool: name,
              value: Some(AskMe),
            )
          // Both have asked before either commits, unless one waits.
          process.sleep(200)
          answer
        })
      process.send(answers, answer)
    })
  })
  let assert Ok(one) = process.receive(answers, 5000)
  let assert Ok(other) = process.receive(answers, 5000)
  assert list.sort([string.inspect(one), string.inspect(other)], string.compare)
    == list.sort(
      [string.inspect(Ok(Nil)), string.inspect(Error(TooManyTools))],
      string.compare,
    )
}

pub fn limits_of_a_board_and_its_cards_are_stored_test() -> Nil {
  use database <- with_db
  let board = "team/" <> fresh("limits")
  let set = fn(task, level) {
    use tx <- storage.transaction(database, fn(failure) { failure })
    autonomy_ceiling.set(tx, board:, task:, level:)
  }
  let read = fn() {
    let assert Ok(limits) = autonomy_ceiling.of_board(database, board)
    limits
  }
  assert autonomy_ceiling.none(read())
  assert set(None, ReversibleOnly) == Ok(Unlimited)
  assert set(Some("a"), ReadOnly) == Ok(Unlimited)
  assert autonomy_ceiling.on(read(), []) == ReversibleOnly
  assert autonomy_ceiling.on(read(), ["a", "b"]) == ReadOnly
  assert autonomy_ceiling.on(read(), ["b"]) == ReversibleOnly
  assert set(Some("a"), Unlimited) == Ok(ReadOnly)
  assert set(None, Unlimited) == Ok(ReversibleOnly)
  assert autonomy_ceiling.none(read())
}

/// A decision that reads the limits keeps them until it is written.
pub fn a_change_waits_for_a_decision_in_flight_test() -> Nil {
  use database <- with_db
  let board = "team/" <> fresh("held")
  let changed = process.new_subject()
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, fn(failure) { failure })
    let assert Ok(Nil) = autonomy_ceiling.hold(tx, board)
    process.spawn(fn() {
      let assert Ok(_) = {
        use other <- storage.transaction(database, fn(failure) { failure })
        autonomy_ceiling.set(other, board:, task: None, level: ReadOnly)
      }
      process.send(changed, Nil)
    })
    assert process.receive(changed, 300) == Error(Nil)
    let assert Ok(limits) = autonomy_ceiling.of_board(tx, board)
    assert autonomy_ceiling.none(limits)
    Ok(Nil)
  }
  assert process.receive(changed, 5000) == Ok(Nil)
  Nil
}
