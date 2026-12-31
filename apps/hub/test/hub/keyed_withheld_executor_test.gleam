import gleam/list
import hub/agent_support
import hub/automation_quarantine_test as agents
import hub/delegation_support as split
import hub/skills.{Address}
import hub/support
import hub/team_board_support as board
import hub/turn_access
import identity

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
