//// The agent of a team asks before a critical action, as the agent of a person
//// does, until a lead turns that off.

import approvals
import autonomy_ceiling
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import hub/autonomy
import hub/company_people
import hub/mcp/tools_support.{type Hub}
import hub/policy_decision.{Allow, Ask, ByLevel, ByTeam, Decision, Example}
import hub/policy_preview.{Draft}
import hub/send_record
import hub/send_support
import hub/support.{type Turn, Turn}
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
  let turn = fn() {
    let question = support.fresh("drop")
    let url =
      "/api/v1/teams/" <> team <> "/sessions/" <> question <> "/messages"
    let body = [#("text", json.string(question))]
    let request =
      support.post(url, support.access_token, support.fresh("key"), body)
    let assert #(202, _) = support.send(context, request)
    let #(claim_key, claim) = support.claim_until(context, question, 1000)
    Turn(
      id: support.text_of(claim, "turn_id"),
      token: support.text_of(claim, "token"),
      claim_key:,
    )
  }
  run(hub, admin, team, turn)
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

  // Any member may answer, not only whoever talks to the agent.
  let member = company_people.someone(hub.database, "Member").id
  join(hub, admin, team, member)
  let asked = turn()
  assert tools_support.call(hub, asked, "c5", "drop", "{}")
    == send_support.waiting
  let request = send_record.request_id(asked.id, "c5")
  let assert Ok(Some(question)) = approvals.find_question(hub.database, request)
  assert approvals.decide(
      approvals.postgres(hub.database),
      request_id: request,
      person: member,
      action_digest: question.action_digest,
      decision: approvals.Approve,
    )
    |> result.is_ok

  set_asks(hub, team, False)
  let assert #(200, _) = tools_support.call(hub, turn(), "c3", "drop", "{}")
  assert tools_support.sends(hub) == 1
  // The switch takes away only this question: a limit still asks.
  let assert Ok(_) = {
    use tx <- storage.transaction(hub.database, fn(failure) { failure })
    let board = "team/" <> team
    autonomy_ceiling.set(tx, board:, task: None, level: ReversibleOnly)
  }
  assert tools_support.call(hub, turn(), "c6", "drop", "{}")
    == send_support.waiting
  let assert Ok(_) = {
    use tx <- storage.transaction(hub.database, fn(failure) { failure })
    let board = "team/" <> team
    autonomy_ceiling.set(tx, board:, task: None, level: Unlimited)
  }
  set_asks(hub, team, True)
  assert tools_support.call(hub, turn(), "c4", "drop", "{}")
    == send_support.waiting
}

pub fn the_preview_says_what_the_team_is_asked_test() -> Nil {
  use hub, _, team, _ <- with_team
  let person = people.local_user.id
  let example = Example(person, Some("team/" <> team), hub.server <> "/drop")
  let verdict = fn() {
    let draft = Draft(None, [], [], [example])
    let assert Ok(found) = policy_preview.run(hub.context, draft, "local")
    let assert [row] = found.rows
    row.before
  }
  assert verdict() == Decision(Ask, ByTeam, [person], [])
  set_asks(hub, team, False)
  assert verdict() == Decision(Allow, ByLevel, [], [])
}
