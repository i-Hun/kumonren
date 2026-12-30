//// The turn of a shared thread has the one tool that its claim
//// lists, and no board or skills of its own.

import engine/guidance
import engine/hub_client
import engine/model_profile
import engine/sending
import gleam/list
import gleam/option.{None, Some}

fn claimed(tools: List(String)) -> hub_client.Turn {
  hub_client.Turn(
    vision: hub_client.TextOnly,
    agent: Some(hub_client.WrittenAgent(
      name: "shared thread",
      instructions: "You answer in a thread.",
      skills: hub_client.NamesNoSkills,
    )),
    check: None,
    script: None,
    own_instructions: "",
    delegation: None,
    worktree: None,
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: [],
    claim_seconds: 900,
    question: "Make a card",
    tools:,
    sandbox: None,
    profile: model_profile.Guided,
  )
}

fn names(turn: hub_client.Turn) -> List(String) {
  list.append(guidance.without_sandbox(turn).tools, sending.offered(turn))
  |> list.map(fn(tool) { tool.name })
}

pub fn a_member_is_offered_the_card_tool_and_nothing_of_their_own_test() -> Nil {
  assert names(claimed(["create_card"])) == ["read_result", "create_card"]
}

pub fn without_the_tool_in_the_claim_there_is_no_card_test() -> Nil {
  assert names(claimed([])) == ["read_result"]
}
