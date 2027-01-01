import agent_keys
import exception
import gleam/json
import gleam/list
import gleam/option.{Some}
import hub/agent_support
import hub/automation_quarantine_test as agents
import hub/delegation_support as split
import hub/keyed_get_support as fixture
import hub/keyed_operator
import hub/skills.{Address}
import hub/support
import hub/team_board_support as board
import hub/turn_access
import identity
import simplifile

/// What is taken from a lead is taken from whom it hands work to.
pub fn an_executor_carries_the_agents_of_its_leads_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  let name = support.fresh("lead")
  agent_support.publish(
    world.database,
    "company",
    name,
    1,
    "tools: [sandbox, split_task]\n",
    "Do it.",
  )
  let title = support.fresh("Lead")
  let task = board.added(world, title, "agent")
  let _ = agents.choose(world, task, name)
  let assert #(200, _) = board.act(world, task, "start", board.at(0))
  let #(lead, _) = split.take(context, title)
  // The part is for another agent, so only the chain names the lead.
  let other = support.fresh("helper")
  agent_support.publish(
    world.database,
    "company",
    other,
    1,
    "tools: [sandbox]\n",
    "Help.",
  )
  let part = split.part(support.fresh("Part"), "company/" <> other)
  split.splits(context, lead, [part])
  let #(executor, _) = split.take(context, part.title)
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      executor.token,
      executor.id,
    )
  let assert Ok(authority) = turn_access.authority(context, grant)
  assert list.contains(authority.agents, Address("company", other))
  assert list.contains(authority.agents, Address("company", name))
}

/// The agent of a team that nobody published has the address of the team.
pub fn a_key_can_be_taken_from_the_own_agent_of_a_team_test() -> Nil {
  use world <- split.with_board
  let place = support.fresh("grants")
  let assert Ok(Nil) = simplifile.write(fixture.grants("unread"), to: place)
  use <- exception.defer(fn() {
    assert simplifile.delete(place) == Ok(Nil)
  })
  let withhold = fn(address) {
    keyed_operator.run(world.database, fn(_) { Some(place) }, [
      "withhold",
      "health",
      address,
    ])
  }
  let nobody = "team/" <> support.fresh("t")
  assert withhold(nobody) == Error(keyed_operator.NoSuchAgent(nobody))
  let shared = "team/" <> world.team
  assert withhold(shared) == Ok("health " <> shared)
  let question = support.fresh("Question")
  let path =
    "/api/v1/teams/"
    <> world.team
    <> "/sessions/"
    <> support.fresh("chat")
    <> "/messages"
  let assert #(202, _) =
    support.send(
      world.context,
      support.post(path, support.access_token, support.fresh("k"), [
        #("text", json.string(question)),
      ]),
    )
  let #(turn, _) = split.take(world.context, question)
  let assert Ok(grant) =
    identity.verify_turn_token(
      world.context.turn_key,
      world.context.clock,
      turn.token,
      turn.id,
    )
  let assert Ok(authority) = turn_access.authority(world.context, grant)
  assert authority.agents == [Address("team", world.team)]
  assert agent_keys.of(world.database, [#("team", world.team)])
    == Ok(["health"])
}
