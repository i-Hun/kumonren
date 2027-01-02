//// The agent of a team asks before a critical action, as the agent of a person
//// does, until a lead turns that off.

import approval_rules
import approvals
import audit
import autonomy_ceiling
import exception
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/api_session_support as browser
import hub/approval_api
import hub/autonomy
import hub/company_people
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/keyed_get
import hub/keyed_get_support as keyed
import hub/keyed_resume_test as resume
import hub/mcp/tools_support.{type Hub}
import hub/policy_decision.{
  type Decision, Allow, Ask, ByLevel, ByTeam, Decision, Example,
}
import hub/policy_preview.{Draft}
import hub/send_record
import hub/send_support
import hub/support.{type Turn}
import hub/team_board/due
import hub/team_board_support.{World} as board
import hub/team_question_support as questions
import people
import person_autonomy.{ReversibleOnly, Unlimited}
import rights
import storage

/// A hub with a team of the local user, and a new turn of its agent on each
/// call of `turn`.
fn with_team(run: fn(Hub, String, String, fn() -> Turn) -> Nil) -> Nil {
  use plain <- tools_support.hub_at(autonomy.Full, tools_support.Works, fn(_) {
    Nil
  })
  let context = support.with_sandboxes(plain.context)
  support.drain(context)
  let hub = tools_support.Hub(..plain, context:)
  tools_support.publish(hub, tools_support.text("ask_alone"))
  use admin <- company_people.with_administrator(hub.database)
  let person = people.local_user.id
  let team = company_people.team_of(hub.database, admin, person)
  run(hub, admin, team, fn() { team_turn(context, team).0 })
}

fn team_turn(context: Context, team: String) -> #(Turn, String) {
  let question = support.fresh("drop")
  let url = "/api/v1/teams/" <> team <> "/sessions/" <> question <> "/messages"
  let body = [#("text", json.string(question))]
  let request =
    support.post(url, support.access_token, support.fresh("key"), body)
  let assert #(202, _) = support.send(context, request)
  turns.take(context, question)
}

fn join(hub: Hub, admin: String, team: String, member: String) -> Nil {
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(hub.database),
      scope: "team/" <> team,
      member:,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  Nil
}

fn set_asks(hub: Hub, team: String, asks: Bool) -> Nil {
  let assert Ok(_) = {
    use tx <- storage.transaction(hub.database, fn(failure) { failure })
    autonomy_ceiling.set_team_asks(tx, "team/" <> team, asks)
  }
  Nil
}

pub fn the_agent_of_a_team_asks_before_a_critical_action_test() -> Nil {
  use hub, admin, team, turn <- with_team
  let first = turn()
  assert tools_support.call(hub, first, "c1", "drop", "{}")
    == send_support.waiting
  assert tools_support.sends(hub) == 0
  // A tool that changes nothing critical goes at once, as for a person.
  let assert #(200, _) = tools_support.call(hub, turn(), "c2", "find", "{}")
  assert tools_support.sends(hub) == 1

  let #(company, member, member_id) = browser.company(hub.context, "Member")
  join(hub, admin, team, member_id)
  let asked = turn()
  assert tools_support.call(hub, asked, "c5", "drop", "{}")
    == send_support.waiting
  let assert #(200, _) = send_support.wait(hub.context, asked)
  let assert Ok(Some(card)) = approval_api.card(hub.context, asked.id)
  assert questions.inbox(company, member) == "{\"approvals\":[]}"
  assert approval_rules.asked_of(hub.database, card.question.request_id)
    == Ok([people.local_user.id])

  set_asks(hub, team, False)
  let assert #(200, _) = tools_support.call(hub, turn(), "c3", "drop", "{}")
  assert tools_support.sends(hub) == 1
  // The switch takes away only this question: a limit still asks.
  set_asks(hub, team, True)
  let assert Ok(_) = {
    use tx <- storage.transaction(hub.database, fn(failure) { failure })
    let board = "team/" <> team
    autonomy_ceiling.set(tx, board:, task: None, level: ReversibleOnly)
  }
  let restricted = turn()
  assert tools_support.call(hub, restricted, "c6", "drop", "{}")
    == send_support.waiting
  assert approval_rules.asked_of(
      hub.database,
      send_record.request_id(restricted.id, "c6"),
    )
    == Ok([people.local_user.id])
  let assert Ok(_) = {
    use tx <- storage.transaction(hub.database, fn(failure) { failure })
    let board = "team/" <> team
    autonomy_ceiling.set(tx, board:, task: None, level: Unlimited)
  }
  set_asks(hub, team, True)
  assert tools_support.call(hub, turn(), "c4", "drop", "{}")
    == send_support.waiting
}

pub fn owner_scoped_team_previews_match_the_recorded_answerer_test() -> Nil {
  use hub, admin, team, turn <- with_team
  let person = people.local_user.id
  let member = company_people.someone(hub.database, "Member").id
  let lead = company_people.someone(hub.database, "Lead").id
  join(hub, admin, team, member)
  join(hub, admin, team, lead)
  company_people.lead(hub.database, admin, team, lead)
  let tool = hub.server <> "/drop"
  let example = Example(person, Some("team/" <> team), tool)
  let verdict = fn(rules) {
    let draft = Draft(None, rules, [], [example])
    let assert Ok(found) = policy_preview.run(hub.context, draft, "local")
    let assert [row] = found.rows
    row
  }
  let restricted = verdict([approval_rules.Rule(tool, [lead])])
  assert restricted.after == Decision(Ask, policy_decision.ByRule, [lead], [])
  let preview = verdict([]).before
  let asked = turn()
  record_critical(hub, team, asked)
  assert tools_support.call(hub, asked, "drop", "drop", "{}")
    == send_support.waiting
  let id = send_record.request_id(asked.id, "drop")
  let expected = Decision(Ask, ByTeam, [person], [])
  assert #(preview, recent_critical(hub, team)) == #(expected, expected)
  assert approval_rules.asked_of(hub.database, id) == Ok([person])
  set_asks(hub, team, False)
  assert verdict([]).before == Decision(Allow, ByLevel, [], [])
  let critical = Draft(Some(autonomy.Critical), [], [], [example])
  let assert Ok(found) = policy_preview.run(hub.context, critical, "local")
  let assert [row] = found.rows
  assert row.after == Decision(Ask, ByLevel, [person], [])
  set_asks(hub, team, True)

  let assert Ok(Nil) =
    approval_rules.put(hub.database, tool:, approvers: [lead], person:)
  use <- exception.defer(fn() {
    let assert Ok(True) = approval_rules.remove(hub.database, tool)
  })
  let ruled = turn()
  assert tools_support.call(hub, ruled, "drop", "drop", "{}")
    == send_support.waiting
  assert approval_rules.asked_of(
      hub.database,
      send_record.request_id(ruled.id, "drop"),
    )
    == Ok([lead])
}

pub fn a_scheduled_team_card_resumes_after_a_member_answers_test() -> Nil {
  use hub, admin, team, _ <- with_team
  let person = people.local_user.id
  let #(context, member, member_id) = browser.company(hub.context, "Member")
  let #(withdrawn_context, withdrawn, withdrawn_id) =
    browser.company(hub.context, "Departing member")
  let lead = company_people.someone(hub.database, "Lead").id
  let disabled = company_people.someone(hub.database, "Disabled").id
  join(hub, admin, team, member_id)
  join(hub, admin, team, withdrawn_id)
  join(hub, admin, team, lead)
  join(hub, admin, team, disabled)
  company_people.lead(hub.database, admin, team, lead)
  let assert Ok(Nil) =
    people.disable(hub.context.people, person_id: disabled, by: audit.Engine)
  let world = World(hub.context, hub.database, admin, team, people.local_user)
  board.set_default(world)
  let title = support.fresh("Scheduled")
  let card = board.added(world, title, "agent")
  let assert #(200, _) =
    board.act(world, card, "schedule", [
      #("revision", json.int(0)),
      #("start_at", json.int(1)),
    ])
  due.pass(hub.context)
  let #(turn, _) = turns.take(hub.context, title)
  record_critical(hub, team, turn)
  assert tools_support.call(hub, turn, "drop", "drop", "{}")
    == send_support.waiting
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert Ok(Some(waiting)) = approval_api.card(hub.context, turn.id)
  let question = waiting.question
  let expected =
    list.sort([person, member_id, withdrawn_id, lead], string.compare)
  assert approval_rules.asked_of(hub.database, question.request_id)
    == Ok(expected)
  assert recent_critical(hub, team) == Decision(Ask, ByTeam, expected, [])
  assert string.contains(questions.inbox(context, member), question.request_id)
  let #(outside, stranger, _) = browser.company(hub.context, "Outside")
  assert questions.answer(outside, stranger, question) == 404
  assert !turns.claimable(hub.context, title)
  assert tools_support.sends(hub) == 0

  assert string.contains(
    questions.inbox(withdrawn_context, withdrawn),
    question.request_id,
  )
  questions.withdraw(hub.database, admin, team, withdrawn_id)
  assert questions.inbox(withdrawn_context, withdrawn) == "{\"approvals\":[]}"
  assert questions.answer(withdrawn_context, withdrawn, question) == 404
  let assert Ok(#(_, session)) = approval_api.owner_of(hub.context, turn.id)
  let to =
    approval_api.Answer(withdrawn_id, session, turn.id, question.request_id)
  assert approval_api.settle(
      hub.context,
      to,
      approvals.Approve,
      question.action_digest,
    )
    == Error(approval_api.Question(approvals.NotAnApprover))

  assert questions.answer(context, member, question) == 200
  let #(resumed, _) = turns.take(hub.context, title)
  assert resumed.id == turn.id
  let assert #(200, _) = tools_support.call(hub, resumed, "drop", "drop", "{}")
  assert tools_support.sends(hub) == 1
  turns.finish(hub.context, resumed, "Removed")
}

pub fn a_team_member_can_release_a_bodyless_keyed_delete_once_test() -> Nil {
  use hub, admin, team, _ <- with_team
  let #(company, member, member_id) = browser.company(hub.context, "Member")
  let #(departing, withdrawn, withdrawn_id) =
    browser.company(hub.context, "Departing member")
  join(hub, admin, team, member_id)
  join(hub, admin, team, withdrawn_id)
  let assert Ok(grants) =
    keyed.grants("unused")
    |> string.replace("[\"GET\"]", "[\"DELETE\",\"PATCH\"]")
    |> string.replace("team/ops", "team/" <> team)
    |> keyed_get.parse
  let sent = process.new_subject()
  let transport =
    keyed_get.Client(
      grants:,
      resolve: fn(_) { [[93, 184, 216, 34]] },
      read: fn(_) { Ok("synthetic-token") },
      send: fn(outgoing: keyed_get.Outgoing) {
        process.send(sent, outgoing.method)
        Ok(#(204, None))
      },
    )
  let context =
    Context(
      ..hub.context,
      keyed_get: transport,
      launcher_token: Some(keyed.launcher),
    )
  let #(chat, claim) = team_turn(context, team)
  let sandbox = turns.sandbox_name(claim)
  assert resume.start(context, sandbox, chat, "DELETE", []) == #(202, "")
  resume.journal(context, chat, "held", [history.CallHeld(resume.call_id)])
  let assert #(200, _) = send_support.wait(context, chat)
  let assert Ok(Some(waiting)) = approval_api.card(context, chat.id)
  assert questions.inbox(company, member) == "{\"approvals\":[]}"
  assert approval_rules.asked_of(hub.database, waiting.question.request_id)
    == Ok([people.local_user.id])
  assert process.receive(sent, within: 0) == Error(Nil)

  let world = World(context, hub.database, admin, team, people.local_user)
  board.set_default(world)
  let start = fn(title, limit) {
    let task = board.added(world, title, "agent")
    case limit {
      None -> Nil
      Some(limit) -> {
        let assert Ok(_) = {
          use tx <- storage.transaction(hub.database, fn(failure) { failure })
          autonomy_ceiling.set(
            tx,
            board: "team/" <> team,
            task: Some(task),
            level: limit,
          )
        }
        Nil
      }
    }
    let assert #(200, _) = board.act(world, task, "start", board.at(0))
    let #(turn, claim) = turns.take(context, title)
    #(turn, turns.sandbox_name(claim))
  }
  let title = support.fresh("Keyed removal")
  let #(turn, sandbox) = start(title, None)
  assert resume.start(context, sandbox, turn, "DELETE", []) == #(202, "")
  resume.journal(context, turn, "held", [history.CallHeld(resume.call_id)])
  let assert #(200, _) = send_support.wait(context, turn)
  let assert Ok(Some(card)) = approval_api.card(context, turn.id)
  assert process.receive(sent, within: 0) == Error(Nil)
  assert !turns.claimable(context, title)
  assert string.contains(
    questions.inbox(departing, withdrawn),
    card.question.request_id,
  )
  questions.withdraw(hub.database, admin, team, withdrawn_id)
  assert questions.inbox(departing, withdrawn) == "{\"approvals\":[]}"
  assert questions.answer(departing, withdrawn, card.question) == 404

  assert questions.answer(company, member, card.question) == 200
  let #(resumed, _) = turns.take(context, title)
  assert resumed.id == turn.id
  resume.journal(context, resumed, "resumed", [
    history.CallStarted(resume.call_id),
  ])
  assert resume.send_prepared(context, sandbox, resumed) == #(200, "204")
  assert resume.send_prepared(context, sandbox, resumed) == #(200, "204")
  assert process.receive(sent, within: 0) == Ok("DELETE")
  assert process.receive(sent, within: 0) == Error(Nil)
  turns.finish(context, resumed, "Removed")

  set_asks(hub, team, False)
  let #(unlimited, sandbox) = start(support.fresh("No team question"), None)
  assert resume.start(context, sandbox, unlimited, "DELETE", [])
    == #(200, "204")
  assert approval_api.card(context, unlimited.id) == Ok(None)
  assert process.receive(sent, within: 0) == Ok("DELETE")
  turns.finish(context, unlimited, "Removed")

  set_asks(hub, team, True)
  use method <- list.each(["DELETE", "PATCH"])
  let #(limited, sandbox) =
    start(support.fresh("Card limit"), Some(ReversibleOnly))
  assert resume.start(context, sandbox, limited, method, []) == #(202, "")
  let assert Ok(Some(card)) = approval_api.card(context, limited.id)
  assert questions.answer(company, member, card.question) == 404
  assert approval_rules.asked_of(hub.database, card.question.request_id)
    == Ok([people.local_user.id])
  assert process.receive(sent, within: 0) == Error(Nil)
  turns.finish(context, limited, "Not sent")
}

fn record_critical(hub: Hub, team: String, turn: Turn) -> Nil {
  set_asks(hub, team, False)
  let assert #(200, _) =
    tools_support.call(hub, turn, "recent-drop", "drop", "{}")
  assert tools_support.sends(hub) == 1
  set_asks(hub, team, True)
}

fn recent_critical(hub: Hub, team: String) -> Decision {
  let assert Ok(found) =
    policy_preview.run(hub.context, Draft(None, [], [], []), "local")
  let example =
    Example(people.local_user.id, Some("team/" <> team), hub.server <> "/drop")
  let assert [row] =
    list.filter(found.rows, fn(row) { row.example == Some(example) })
  row.before
}
