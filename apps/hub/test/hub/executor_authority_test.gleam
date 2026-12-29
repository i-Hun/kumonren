//// Persisted work can cross more than one edge. Creating another split via
//// an executor token remains forbidden, even for an agent naming split_task.

import audit
import delegation
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/agent_support
import hub/context.{Context}
import hub/delegation_support as split
import hub/executor_board_test
import hub/paying_session
import hub/send_support
import hub/split_parts
import hub/support
import hub/team_board/shared
import hub/team_board/start
import hub/team_board_support.{type World} as board
import identity
import people
import sessions
import skill_hub

fn share(
  world: World,
  scope: String,
  grant: skill_hub.Grant,
  seen: Int,
) -> Nil {
  let assert Ok(_) =
    skill_hub.change_access(
      skill_hub.postgres(world.database),
      scopes: [scope],
      scope:,
      name: "lead",
      with: "team/" <> world.team,
      grant:,
      seen:,
      person: "other",
    )
  Nil
}

fn lead(world: World, name: String) -> support.Turn {
  let text = support.fresh("Lead")
  let path =
    "/api/v1/teams/"
    <> world.team
    <> "/sessions/"
    <> support.fresh("s")
    <> "/messages"
  let assert #(202, _) =
    support.send(
      world.context,
      support.post(path, support.access_token, text, [
        #("text", json.string(text)),
        #("agent", json.string(name)),
      ]),
    )
  split.take(world.context, text).0
}

fn nested(world: World) -> #(String, String) {
  let scope = "team/" <> support.fresh("other")
  let tools = "tools: [split_task, sandbox]\n"
  agent_support.publish(world.database, scope, "lead", 1, tools, "Lead.")
  share(world, scope, skill_hub.given, 0)
  let middle = support.fresh("middle")
  agent_support.publish(
    world.database,
    "company",
    middle,
    1,
    tools,
    "Delegate.",
  )
  let parent = lead(world, scope <> "/lead")
  let work = split.part(support.fresh("Middle"), "company/" <> middle)
  assert split.split(world.context, parent, [work]) == send_support.waiting
  let #(worker, claim) = split.take(world.context, work.title)
  assert split.split(world.context, worker, split.two()).0 == 403
  let assert Ok(grant) =
    identity.read_turn_token(
      world.context.turn_key,
      world.context.clock,
      worker.token,
    )
  let assert Some(version) = grant.written_agent
  let task = delegation.task_id(worker.id, "stored", 0)
  let team = shared.new(world.context, world.team, audit.Engine)
  let person = people.local_user.id
  let assert Ok(session) =
    start.conversation(team, person, shared.conversation_name(1, task))
  let work = split.part(support.fresh("Nested"), "")
  let assert Ok(stored) =
    delegation.add(
      world.database,
      delegation.New(
        lead_turn_id: worker.id,
        call_id: "stored",
        background: True,
        lead_session_id: grant.session_id,
        person:,
        team: world.team,
        digest: delegation.digest([work], 60),
        lead_agent: version,
        lead_model: support.text_of(claim, "model"),
        wait_seconds: 3600,
      ),
      [
        delegation.Part(
          0,
          task,
          session,
          work.title,
          work.instructions,
          work.agent,
        ),
      ],
    )
  let assert Ok(Nil) = split_parts.start(world.context, stored, stored.parts)
  #(scope, work.title)
}

pub fn a_resumed_specialist_still_depends_on_the_leads_share_test() -> Nil {
  use world <- split.with_board
  let scope = "team/" <> support.fresh("other")
  let tools = "tools: [split_task, sandbox]\n"
  agent_support.publish(world.database, scope, "lead", 1, tools, "Lead.")
  share(world, scope, skill_hub.given, 0)
  let specialist = support.fresh("specialist")
  agent_support.publish(
    world.database,
    "company",
    specialist,
    1,
    tools,
    "Help.",
  )
  let parent = lead(world, scope <> "/lead")
  let work = split.part(support.fresh("Work"), "company/" <> specialist)
  let args =
    split.arguments([work], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let context = world.context
  let assert #(200, _) = split.call(context, parent, args)
  let task = delegation.task_id(parent.id, "split", 0)
  let #(first, _) = split.take(context, work.title)
  let assert #(200, _) = board.act(world, task, "stop", board.at(1))
  let assert Ok(_) = sessions.confirm_stop(context.turns, first.id, 1)
  assert board.status(world, task) == "ready"
  executor_board_test.resume(world, parent, task, first.id)
  let #(again, claim) = split.take(context, work.title)
  assert again.id != first.id
  assert !list.contains(split.tools(claim), "control_executor")
  let assert Ok(Some(group)) =
    delegation.find(world.database, parent.id, "split")
  let assert [part] = group.parts
  assert paying_session.of(world.database, part.session_id)
    == Ok(group.lead_session_id)
  let renew = fn() {
    support.call(context, again, again.token, "renew", "renew", [])
  }
  assert renew().0 == 200
  share(world, scope, skill_hub.not_given, 1)
  assert renew() == #(409, "{\"error\":\"turn_stopped\"}")
}

pub fn revoked_grandparent_blocks_background_claim_test() -> Nil {
  use world <- board.with_world
  let #(scope, marker) = nested(world)
  share(world, scope, skill_hub.not_given, 1)
  assert !split.claimable(world.context, marker)
}

pub fn revoked_grandparent_stops_an_already_claimed_executor_test() -> Nil {
  use world <- board.with_world
  let #(scope, marker) = nested(world)
  let #(turn, _) = split.take(world.context, marker)
  let assert Ok(grant) =
    identity.read_turn_token(
      world.context.turn_key,
      world.context.clock,
      turn.token,
    )
  let db = world.database
  let assert Ok(Some(child)) = delegation.of_part(db, grant.session_id)
  let assert Ok(Some(parent)) = delegation.of_part(db, child.lead_session_id)
  assert paying_session.of(db, grant.session_id) == Ok(parent.lead_session_id)
  let renew = fn() {
    support.call(world.context, turn, turn.token, "renew", "renew", [])
  }
  assert renew().0 == 200
  share(world, scope, skill_hub.not_given, 1)
  assert renew() == #(409, "{\"error\":\"turn_stopped\"}")
}

pub fn revoked_specialist_cannot_release_a_saved_answer_test() -> Nil {
  use world <- board.with_world
  let scope = "team/" <> support.fresh("other")
  agent_support.publish(world.database, scope, "lead", 1, "", "Help.")
  share(world, scope, skill_hub.given, 0)
  let parent = split.lead(world).turn
  let work = split.part(support.fresh("Specialist"), scope <> "/lead")
  let collect = fn() { split.split(world.context, parent, [work]) }
  assert collect() == send_support.waiting
  let #(worker, _) = split.take(world.context, work.title)
  let secret = support.fresh("confidential")
  split.finish(world.context, worker, secret)
  assert string.contains(collect().1, secret)
  share(world, scope, skill_hub.not_given, 1)
  assert !string.contains(collect().1, secret)
}

pub fn a_queued_background_answer_is_checked_again_at_delivery_test() -> Nil {
  use world <- board.with_world
  let scope = "team/" <> support.fresh("other")
  agent_support.publish(world.database, scope, "lead", 1, "", "Help.")
  share(world, scope, skill_hub.given, 0)
  let parent = split.lead(world).turn
  let work = split.part(support.fresh("Specialist"), scope <> "/lead")
  let arguments =
    string.replace(
      split.arguments([work], 60),
      "\"parts\":",
      "\"background\":true,\"parts\":",
    )
  assert split.named(world.context, parent, "background", arguments).0 == 200
  let #(worker, _) = split.take(world.context, work.title)
  let secret = support.fresh("confidential")
  split.finish(world.context, worker, secret)
  split_parts.pass(world.context)
  let poll = fn() {
    support.call(world.context, parent, parent.token, "steering", "read", [])
  }
  assert string.contains(poll().1, secret)
  share(world, scope, skill_hub.not_given, 1)
  assert poll() == #(409, "{\"error\":\"turn_stopped\"}")
}

pub fn a_model_answer_is_not_delivered_after_revocation_during_the_send_test() -> Nil {
  use world <- board.with_world
  let #(scope, marker) = nested(world)
  let #(turn, _) = split.take(world.context, marker)
  let sends = process.new_subject()
  let provider =
    support.provider(sends, support.model, fn() {
      share(world, scope, skill_hub.not_given, 1)
    })
  let context = Context(..world.context, provider: Some(provider))
  let ask = fn() {
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "request",
      support.model_body(support.model),
    )
  }
  assert ask() == #(409, "{\"error\":\"turn_stopped\"}")
  assert !string.contains(ask().1, "synthetic output")
  assert support.count(sends) == 1
}
