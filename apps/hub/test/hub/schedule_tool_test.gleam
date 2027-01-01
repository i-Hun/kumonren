//// The tool `schedule` of a turn: what the agent of a person keeps for later,
//// and when it has to ask first.

import approval_rules
import autonomy_store
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/api_session_support as browser
import hub/autonomy
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/send_support
import hub/stuck_support.{type Owner, Owner} as board
import hub/support.{type Turn}
import hub/team_board/personal
import person_autonomy
import pog
import storage
import task_history
import triggers

fn hub(run: fn(Context, pog.Connection) -> Nil) -> Nil {
  use database <- support.with_database
  let context =
    Context(
      ..support.hub(database, None),
      approval_seconds: 600,
      autonomy: autonomy.Full,
    )
  support.drain(context)
  run(context, database)
}

/// The company asks about new schedules, whatever the person chose.
fn asking(run: fn(Context, pog.Connection) -> Nil) -> Nil {
  use context, database <- hub
  run(Context(..context, autonomy: autonomy.Read), database)
}

fn start(context: Context) -> #(String, Turn) {
  let session = support.fresh("schedule")
  let turn = support.claimed(context, session)
  // Give the agent the greatest latitude for calls this turn.
  let assert Ok(Nil) = {
    use tx <- storage.transaction(context.database, autonomy_store.NotStored)
    autonomy_store.set_conversation(
      tx,
      person: "local",
      session_id: session,
      value: Some(person_autonomy.Conversation(
        person_autonomy.Chosen(person_autonomy.Yolo),
        None,
      )),
    )
  }
  #(session, turn)
}

fn use_tool(
  context: Context,
  turn: Turn,
  call_id: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "send", [
    #("call_id", json.string(call_id)),
    #("tool", json.string("schedule")),
    #("arguments", json.string(json.to_string(json.object(fields)))),
  ])
}

fn daily(
  name: String,
  more: List(#(String, json.Json)),
) -> List(#(String, json.Json)) {
  [
    #("action", json.string("add")),
    #("name", json.string(name)),
    #("prompt", json.string("Look at the disk.")),
    #("cron", json.string("0 9 * * *")),
    #("zone", json.string("Europe/Berlin")),
    ..more
  ]
}

fn loop_call(
  name: String,
  cadence: List(#(String, json.Json)),
  more: List(#(String, json.Json)),
) -> List(#(String, json.Json)) {
  [
    #("action", json.string("add")),
    #("name", json.string(name)),
    #("prompt", json.string("Look at the disk.")),
    #(
      "loop",
      json.object([
        #("max_ticks", json.int(3)),
        #("spend_micro", json.int(100_000)),
        ..cadence
      ]),
    ),
    ..more
  ]
}

pub fn invalid_loops_are_refused_before_asking_test() -> Nil {
  use context, database <- asking
  let #(session, turn) = start(context)
  let name = support.fresh("guarded-loop")
  let fixed = [#("interval_seconds", json.int(60))]
  let reject = fn(cadence, more) {
    let call = loop_call(name, cadence, more)
    let actual =
      send_support.content(use_tool(context, turn, support.fresh("call"), call))
    assert actual == "not scheduled: invalid_loop"
  }
  reject(fixed, [#("here", json.bool(False))])
  reject(fixed, [#("at", json.string("2100-01-01T00:00:00Z"))])
  reject(fixed, [#("cron", json.string("@daily"))])
  reject(fixed, [#("zone", json.string("UTC"))])
  reject(fixed, [#("script", json.string("df -h"))])
  reject(fixed, [#("report", json.string("kept"))])
  reject(fixed, [#("at", json.null())])
  reject([#("interval_seconds", json.string("60"))], [])
  reject([#("stop", json.string("The disk is clean.")), ..fixed], [])
  reject([#("min_seconds", json.int(60))], [])
  reject([#("min_seconds", json.int(60)), ..fixed], [])
  reject([#("interval_seconds", json.int(0))], [])
  assert named(database, name) == []
  assert send_support.cards(context, session) == []
  let valid = loop_call(name, fixed, [])
  assert use_tool(context, turn, "valid", valid) == send_support.waiting
}

/// What the agent made without a question is in the action log, and a repeat of
/// the call makes nothing new.
pub fn a_schedule_and_a_loop_are_made_at_once_and_can_be_removed_test() -> Nil {
  use context, database <- hub
  let #(session, turn) = start(context)
  let loop = loop_call(_, [#("interval_seconds", json.int(60))], [])
  use #(call_id, fields) <- list.each([
    #("timed", daily(_, [])),
    #("loop", loop),
  ])
  let name = support.fresh(call_id)
  let mark = action_log_support.mark(database)
  let answer =
    send_support.content(use_tool(context, turn, call_id, fields(name)))
  let assert [trigger] = named(database, name)
  assert answer == "scheduled, id: " <> trigger.id
  assert send_support.cards(context, session) == []
  assert send_support.content(use_tool(context, turn, call_id, fields(name)))
    == answer
  assert named(database, name) == [trigger]
  let logged = fn(name) {
    action_log_support.after(database, mark)
    |> action_log_support.named(name)
    |> list.map(fn(one) { one.action.target })
  }
  assert logged("trigger.create") == ["trigger/" <> trigger.id]
  let assert [_] = logged("agent.unasked")
  assert remove(context, turn, "remove-" <> call_id, trigger.id) == "removed"
  assert named(database, name) == []
}

/// Nobody reads the arguments first, so what a person could not see is refused.
pub fn hidden_characters_make_no_schedule_test() -> Nil {
  use context, database <- hub
  let #(_, turn) = start(context)
  let name = support.fresh("hidden") <> "\u{200B}"
  assert string.contains(
    send_support.content(use_tool(context, turn, "c1", daily(name, []))),
    "invisible",
  )
  assert named(database, name) == []
}

pub fn an_approved_loop_is_kept_here_once_test() -> Nil {
  use context, database <- asking
  let #(session, turn) = start(context)
  let name = support.fresh("bounded-loop")
  let call =
    loop_call(
      name,
      [
        #("min_seconds", json.int(60)),
        #("max_seconds", json.int(120)),
        #("stop_condition", json.string("The disk is clean.")),
      ],
      [],
    )
  assert use_tool(context, turn, "add", call) == send_support.waiting
  assert named(database, name) == []
  let card = pending_card(context, session, turn)
  assert string.contains(card.arguments, "The disk is clean.")
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, "approve")
  let resumed = send_support.resume(context, session)
  let answer = send_support.content(use_tool(context, resumed, "add", call))
  let assert [trigger] = named(database, name)
  assert trigger.conversation == Some(session)
  assert answer == "scheduled, id: " <> trigger.id
  assert send_support.content(use_tool(context, resumed, "add", call)) == answer
  assert named(database, name) == [trigger]
  let listed =
    use_tool(context, resumed, "list", [#("action", json.string("list"))])
    |> send_support.content
  let entry = trigger.id <> " \"" <> name <> "\": loop active, next "
  assert string.contains(listed, entry)
}

fn named(database: pog.Connection, name: String) -> List(triggers.Trigger) {
  let assert Ok(all) = triggers.of_person(database, "local")
  list.filter(all, fn(one) { one.name == name })
}

fn remove(context: Context, turn: Turn, call_id: String, id: String) -> String {
  use_tool(context, turn, call_id, [
    #("action", json.string("remove")),
    #("id", json.string(id)),
  ])
  |> send_support.content
}

fn pending_card(
  context: Context,
  session: String,
  turn: Turn,
) -> send_support.Card {
  let assert #(200, _) = send_support.wait(context, turn)
  let assert [card] = send_support.cards(context, session)
  card
}

pub fn a_timed_add_spends_the_human_yes_on_the_shown_arguments_once_test() -> Nil {
  use context, database <- asking
  let #(session, turn) = start(context)
  let name = support.fresh("disk")
  let call = daily(name, [#("here", json.bool(True))])
  let changed_name = support.fresh("changed")
  let changed = daily(changed_name, [])
  assert use_tool(context, turn, "c1", call) == send_support.waiting
  assert named(database, name) == []
  let card = pending_card(context, session, turn)
  assert card.arguments == json.to_string(json.object(call))
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, "approve")
  assert named(database, name) == []
  let resumed = send_support.resume(context, session)
  let refuse_changed = fn() {
    assert string.contains(
      send_support.content(use_tool(context, resumed, "c1", changed)),
      "other arguments",
    )
    assert named(database, changed_name) == []
  }
  refuse_changed()
  assert named(database, name) == []
  let answer = send_support.content(use_tool(context, resumed, "c1", call))
  let assert [trigger] = named(database, name)
  assert answer == "scheduled, id: " <> trigger.id
  assert trigger.conversation == Some(session)
  assert send_support.content(use_tool(context, resumed, "c1", call)) == answer
  refuse_changed()
  assert named(database, name) == [trigger]
  let listed =
    use_tool(context, resumed, "c2", [#("action", json.string("list"))])
    |> send_support.content
  assert string.contains(listed, trigger.id <> " \"" <> name <> "\": cron ")
}

pub fn what_cannot_be_kept_is_refused_and_nobody_is_asked_test() -> Nil {
  use context, database <- asking
  let #(session, turn) = start(context)
  let name = support.fresh("bad")
  let answer = fn(call_id, more) {
    send_support.content(use_tool(context, turn, call_id, daily(name, more)))
  }
  let nowhere = [
    #("action", json.string("add")),
    #("name", json.string(name)),
    #("prompt", json.string("Look.")),
    #("cron", json.string("@daily")),
    #("zone", json.string("Mars/Base")),
  ]
  assert send_support.content(use_tool(context, turn, "c1", nowhere))
    == "not scheduled: unknown_zone"
  assert answer("c2", [#("script", json.string("df -h"))])
    == "not scheduled: no_sandbox"
  assert string.starts_with(
    send_support.content(use_tool(context, turn, "c3", [])),
    "not done: ",
  )
  assert named(database, name) == []
  assert send_support.cards(context, session) == []
}

pub fn a_denied_loop_has_no_automatic_approver_or_schedule_test() -> Nil {
  use context, database <- asking
  assert approval_rules.put(
      database,
      tool: "schedule",
      approvers: ["local", approval_rules.automatic],
      person: "local",
    )
    == Error(approval_rules.Invalid("tool"))
  let #(session, turn) = start(context)
  let name = support.fresh("denied")
  let call = loop_call(name, [#("interval_seconds", json.int(60))], [])
  assert use_tool(context, turn, "c1", call) == send_support.waiting
  assert named(database, name) == []
  let card = pending_card(context, session, turn)
  assert approval_rules.asked_of(database, card.id) == Ok(["local"])
  assert send_support.answer(context, session, turn.id, card, "deny")
    == #(200, "{\"state\":\"denied\",\"replayed\":false}")
  let resumed = send_support.resume(context, session)
  assert string.contains(
    send_support.content(use_tool(context, resumed, "c1", call)),
    "denied",
  )
  assert named(database, name) == []
}

fn on_card(run: fn(Owner, String, Turn) -> Nil) -> Nil {
  use owner <- board.with_owner
  let context =
    Context(..owner.context, autonomy: autonomy.Full, approval_seconds: 600)
  let owner = Owner(..owner, context:)
  let #(_, origin) = board.chat(owner)
  let title = support.fresh("schedule-card")
  let card = board.add(owner, origin, title)
  turns.finish(context, origin, "Added")
  personal.dispatch(context)
  let #(turn, _) = turns.take(context, title)
  run(owner, card, turn)
  turns.finish(context, turn, "Done")
}

fn schedule_decisions(owner: Owner, card: String) -> Int {
  let assert Ok(entries) =
    task_history.read(owner.context.database, "person/" <> owner.id, card, [])
  list.count(entries, fn(entry) {
    entry.change == "agent_decision" && entry.detail == Some("sched")
  })
}

pub fn only_the_first_removal_is_a_card_decision_test() -> Nil {
  use owner, card, turn <- on_card
  board.allow(owner, person_autonomy.Sched)
  let context = owner.context
  let assert Ok(id) =
    triggers.create(context.database, owner.id, future_schedule(), now: 0)

  assert remove(context, turn, "remove", id) == "removed"
  assert triggers.of_person(context.database, owner.id) == Ok([])
  assert schedule_decisions(owner, card) == 1

  assert remove(context, turn, "remove", id) == "removed"
  assert schedule_decisions(owner, card) == 1
  assert remove(context, turn, "again", id) == "removed"
  assert schedule_decisions(owner, card) == 1
}

pub fn reading_and_refused_schedule_requests_are_not_card_decisions_test() -> Nil {
  use owner, card, turn <- on_card
  board.allow(owner, person_autonomy.Sched)
  let context = owner.context
  let listed =
    use_tool(context, turn, "list", [#("action", json.string("list"))])
    |> send_support.content
  assert string.starts_with(listed, "It is now ")
  assert schedule_decisions(owner, card) == 0

  assert send_support.content(use_tool(context, turn, "invalid", daily("", [])))
    == "not scheduled: invalid_name"
  assert schedule_decisions(owner, card) == 0

  assert remove(context, turn, "missing", support.fresh("missing"))
    == "not removed: there is no such schedule"
  assert schedule_decisions(owner, card) == 0
}

fn future_schedule() -> triggers.Draft {
  triggers.draft(
    None,
    "Existing schedule",
    "Example",
    None,
    triggers.once(4_102_444_800),
    None,
    triggers.kept,
  )
}

pub fn no_schedule_exceeds_the_limit_test() -> Nil {
  use owner <- board.with_owner
  let #(session, turn) = board.chat(owner)
  let draft = future_schedule()
  let context = owner.context
  list.repeat(Nil, triggers.per_person)
  |> list.each(fn(_) {
    let assert Ok(_) = triggers.create(context.database, owner.id, draft, 0)
    Nil
  })

  let call = daily("One too many", [])
  assert use_tool(context, turn, "full", call) == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  let assert #(200, body) =
    support.send(
      context,
      browser.ask(owner.browser, http.Get, "/api/v1/sessions/" <> session),
    )
  let assert [card] = send_support.cards_of(body)
  let request =
    send_support.answer_request(session, turn.id, card, "approve")
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  assert support.send(context, request).0 == 200
  let #(resumed, _) = turns.take(context, session)
  assert send_support.content(use_tool(context, resumed, "full", call))
    == "not scheduled: too_many_triggers"
  // Nor can one that the agent makes at once.
  board.allow(owner, person_autonomy.Sched)
  let context = Context(..context, autonomy: autonomy.Full)
  assert send_support.content(use_tool(context, resumed, "at-once", call))
    == "not scheduled: too_many_triggers"
  let assert Ok(kept) = triggers.of_person(context.database, owner.id)
  assert !list.any(kept, fn(trigger) { trigger.name == "One too many" })
}

pub fn only_a_schedule_that_the_agent_decided_is_a_card_decision_test() -> Nil {
  use owner, card, turn <- on_card
  let context = owner.context
  board.allow(owner, person_autonomy.Sched)
  let made = use_tool(context, turn, "made", daily("Later", []))
  let assert "scheduled, id: " <> id = send_support.content(made)
  assert use_tool(context, turn, "made", daily("Later", [])) == made
  let assert Ok([kept]) = triggers.of_person(context.database, owner.id)
  assert kept.id == id
  assert schedule_decisions(owner, card) == 1

  board.ask_about(owner, person_autonomy.Sched)
  assert use_tool(context, turn, "held", daily("Held", []))
    == send_support.waiting
  assert triggers.of_person(context.database, owner.id) == Ok([kept])
  assert schedule_decisions(owner, card) == 1
}
