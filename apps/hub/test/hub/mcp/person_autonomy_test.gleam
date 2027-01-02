//// A call waits for its person or runs as their settings say, inside
//// what the installation allows.

import api_keys
import approval_rules
import autonomy_store
import exception
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/autonomy.{type Autonomy, Full, Reversible}
import hub/context.{type Context, Context, Conversations}
import hub/key_support
import hub/mcp/tools_support.{type Hub, Works}
import hub/policy_decision.{Ask, ByLevel, ByPerson, Decision, Example}
import hub/policy_preview.{Draft}
import hub/send_support
import hub/support
import person_autonomy.{AgentDecides, AskMe}
import pog
import rights
import storage

fn hub_at(level: Autonomy, mark: String, run: fn(Hub) -> Nil) -> Nil {
  use hub <- tools_support.hub_at(level, Works, fn(_) { Nil })
  tools_support.publish(hub, tools_support.text(mark))
  run(hub)
}

fn write(
  database: pog.Connection,
  change: fn(pog.Connection) -> Result(Nil, autonomy_store.Refusal),
) -> Nil {
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, autonomy_store.NotStored)
    change(tx)
  }
  Nil
}

/// The settings of the local user are shared by all tests: put them back.
fn aspect(
  database: pog.Connection,
  aspect: person_autonomy.Aspect,
  value: person_autonomy.Value,
  run: fn() -> Nil,
) -> Nil {
  let level = person_autonomy.Unlimited
  write(database, autonomy_store.set_aspect(_, "local", level, aspect, value))
  use <- exception.defer(fn() {
    write(database, autonomy_store.reset(_, "local"))
  })
  run()
}

fn rule(
  database: pog.Connection,
  tool: String,
  value: person_autonomy.Value,
  run: fn() -> Nil,
) -> Nil {
  write(database, autonomy_store.set_tool(_, "local", tool, Some(value)))
  use <- exception.defer(fn() {
    write(database, autonomy_store.set_tool(_, "local", tool, None))
  })
  run()
}

fn limited(database: pog.Connection, run: fn() -> Nil) -> Nil {
  let choose = fn(mode) {
    write(database, autonomy_store.choose_mode(_, "local", mode))
  }
  choose(person_autonomy.Limited)
  use <- exception.defer(fn() { choose(person_autonomy.default_mode) })
  run()
}

/// Whether the call of this tool in a new conversation waits, after `prepare`.
fn waits(hub: Hub, tool: String, prepare: fn(String) -> Nil) -> Bool {
  let #(session, turn) = send_support.claimed(hub.context)
  prepare(session)
  let reply = tools_support.call(hub, turn, "c1", tool, "{\"id\":7}")
  case reply == send_support.waiting {
    True -> {
      assert tools_support.sends(hub) == 0
      True
    }
    False -> {
      assert send_support.content(reply) == "worked"
      assert tools_support.sends(hub) == 1
      False
    }
  }
}

fn plain(_: String) -> Nil {
  Nil
}

pub fn normal_asks_before_what_cannot_be_undone_also_at_full_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  assert waits(hub, "drop", plain)
  use <- aspect(hub.database, person_autonomy.Final, AgentDecides)
  assert !waits(hub, "drop", plain)
}

pub fn a_change_that_can_be_undone_follows_the_person_test() -> Nil {
  use hub <- hub_at(Full, "ask")
  assert !waits(hub, "drop", plain)
  use <- aspect(hub.database, person_autonomy.Undo, AskMe)
  assert waits(hub, "drop", plain)
}

pub fn a_message_in_the_name_of_the_person_follows_them_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = Context(..hub.context, autonomy: Full)
  let send = fn() {
    let #(_, turn) = send_support.claimed(context)
    send_support.send(context, turn, "c1", send_support.arguments)
  }
  assert send_support.content(send()) == "delivered"
  let assert [_] = send_support.received(hub.sends)
  use <- aspect(hub.database, person_autonomy.Send, AskMe)
  assert send() == send_support.waiting
  assert send_support.received(hub.sends) == []
}

pub fn the_mode_of_the_conversation_counts_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  assert !waits(hub, "drop", tools_support.unattended(hub.database, _))
}

pub fn a_rule_of_a_tool_wins_over_the_aspects_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  use <- rule(hub.database, hub.server <> "/find", AskMe)
  assert waits(hub, "find", plain)
  use <- rule(hub.database, hub.server <> "/drop", AgentDecides)
  assert !waits(hub, "drop", plain)
}

pub fn a_rule_that_asks_holds_when_everything_asks_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  use <- rule(hub.database, hub.server <> "/find", AskMe)
  assert waits(hub, "find", fn(session) {
    let conversation =
      person_autonomy.Conversation(
        mode: person_autonomy.AskAboutAll,
        quote: None,
      )
    write(hub.database, autonomy_store.set_conversation(
      _,
      "local",
      session,
      Some(conversation),
    ))
  })
}

pub fn nothing_goes_past_the_ceiling_test() -> Nil {
  use hub <- hub_at(Reversible, "ask_alone")
  use <- rule(hub.database, hub.server <> "/drop", AgentDecides)
  assert waits(hub, "drop", tools_support.unattended(hub.database, _))
  use sends <- send_support.hub(Ok("delivered"))
  let context = Context(..sends.context, autonomy: Reversible)
  let #(session, turn) = send_support.claimed(context)
  tools_support.unattended(sends.database, session)
  assert send_support.send(context, turn, "c1", send_support.arguments)
    == send_support.waiting
}

pub fn a_named_approver_is_still_asked_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  let tool = hub.server <> "/drop"
  let assert Ok(Nil) =
    approval_rules.put(
      hub.database,
      tool:,
      approvers: ["local"],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(hub.database, tool)
  })
  assert waits(hub, "drop", tools_support.unattended(hub.database, _))
}

/// The same conversation as the hub sees one of a team.
fn of_a_team(context: Context) -> Context {
  let right = context.conversations.right
  let right = fn(session) {
    case right(session) {
      Ok(found) -> {
        let team = "team/sales"
        let scopes = [team, ..found.scopes]
        Ok(rights.SessionRight(..found, team: Some(team), scopes:))
      }
      Error(refusal) -> Error(refusal)
    }
  }
  Context(
    ..context,
    conversations: Conversations(..context.conversations, right:),
  )
}

pub fn a_team_conversation_is_as_before_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = Context(..hub.context, autonomy: Full)
  let #(_, turn) = send_support.claimed(context)
  let sent =
    send_support.send(of_a_team(context), turn, "c1", send_support.arguments)
  assert send_support.content(sent) == "delivered"
}

pub fn a_team_is_told_that_a_critical_tool_waits_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  let #(_, turn) = send_support.claimed(hub.context)
  let team = tools_support.Hub(..hub, context: of_a_team(hub.context))
  assert says_that_it_waits(team, turn)
}

pub fn a_team_is_not_told_that_another_tool_waits_test() -> Nil {
  use hub <- hub_at(Full, "ask")
  let #(_, turn) = send_support.claimed(hub.context)
  let team = tools_support.Hub(..hub, context: of_a_team(hub.context))
  assert !says_that_it_waits(team, turn)
}

fn says_that_it_waits(hub: Hub, turn: support.Turn) -> Bool {
  tools_support.ask(hub, turn, "c2", "describe_tool", [
    #("tool", "\"" <> hub.server <> "/drop\""),
  ])
  |> send_support.content
  |> string.contains("a person has to allow")
}

/// Runs with what makes a conversation one of a key of this person.
fn with_key(hub: Hub, run: fn(fn(String) -> Nil) -> Nil) -> Nil {
  let key = key_support.key(hub.context, "local")
  use <- exception.defer(fn() { key_support.revoke(hub.context, key) })
  use session <- run
  let assert Ok(Nil) =
    api_keys.keep_session(hub.database, session_id: session, key_id: key.id)
  Nil
}

pub fn a_program_is_not_asked_where_the_person_set_nothing_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  use paid <- with_key(hub)
  assert !waits(hub, "drop", paid)
}

pub fn a_programs_own_question_is_not_a_team_question_in_preview_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  use paid <- with_key(hub)
  assert !waits(hub, "drop", paid)
  use <- aspect(hub.database, person_autonomy.Final, AskMe)
  let draft = Draft(Some(autonomy.Critical), [], [], [])
  let assert Ok(found) = policy_preview.run(hub.context, draft, "local")
  let example = Example("local", None, hub.server <> "/drop")
  let assert [row] =
    list.filter(found.rows, fn(row) { row.example == Some(example) })
  assert row.before == Decision(Ask, ByPerson, ["local"], [])
  assert row.after == Decision(Ask, ByLevel, ["local"], [])
}

pub fn a_conversation_of_a_key_follows_what_the_person_asks_about_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  use paid <- with_key(hub)
  {
    use <- aspect(hub.database, person_autonomy.Final, AskMe)
    assert waits(hub, "drop", paid)
    assert !waits(hub, "find", paid)
  }
  {
    use <- rule(hub.database, hub.server <> "/drop", AskMe)
    assert waits(hub, "drop", paid)
  }
  use <- rule(hub.database, hub.server <> "/find", AskMe)
  assert waits(hub, "find", paid)
}

pub fn a_conversation_of_a_key_follows_the_mode_of_the_person_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  use paid <- with_key(hub)
  use <- limited(hub.database)
  assert waits(hub, "drop", paid)
  // What they let the agent decide needs no answer here either.
  use <- rule(hub.database, hub.server <> "/drop", AgentDecides)
  assert !waits(hub, "drop", paid)
}

pub fn a_message_of_a_program_follows_the_person_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = Context(..hub.context, autonomy: Full)
  let key = key_support.key(context, "local")
  use <- exception.defer(fn() { key_support.revoke(context, key) })
  use <- aspect(hub.database, person_autonomy.Send, AskMe)
  let turn = key_support.asked(context, key, "orders")
  assert send_support.send(context, turn, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  // The question is in the conversation as its person sees it.
  let session = key_support.full(key, "orders")
  let assert [card] = send_support.cards(context, session)
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, "approve")
  assert send_support.received(hub.sends) == []
}

pub fn a_mode_of_the_conversation_outweighs_a_rule_that_lets_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  use <- rule(hub.database, hub.server <> "/drop", AgentDecides)
  assert !waits(hub, "drop", plain)
  assert waits(hub, "drop", fn(session) {
    let mode = person_autonomy.Chosen(person_autonomy.Limited)
    write(hub.database, autonomy_store.set_conversation(
      _,
      "local",
      session,
      Some(person_autonomy.Conversation(mode:, quote: None)),
    ))
  })
}

/// The list of tools tells the model what waits.
pub fn the_description_of_a_tool_says_whether_it_waits_test() -> Nil {
  use hub <- hub_at(Full, "ask_alone")
  use value <- list.each([#(None, True), #(Some(Nil), False)])
  let #(session, turn) = send_support.claimed(hub.context)
  case value.0 {
    None -> Nil
    Some(Nil) -> tools_support.unattended(hub.database, session)
  }
  assert says_that_it_waits(hub, turn) == value.1
}
