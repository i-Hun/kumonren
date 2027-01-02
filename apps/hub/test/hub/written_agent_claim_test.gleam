//// Who gets a written agent at the claim of a turn, and when nobody does.

import audit
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/agent_support
import hub/context.{type Context}
import hub/support.{type Turn}
import hub/written_agent.{
  type Answering, type Stop, Answering, NotThere, Unknown,
}
import sessions
import skill_hub

/// A conversation with an agent, `scope/name`, and its next turn, which a hub
/// that compares reports has claimed.
fn claimed_elsewhere(context: Context, agent: String) -> #(String, Turn) {
  let session = support.fresh("s")
  let question = support.fresh("question")
  let assert #(202, _) = agent_support.say(context, session, question, agent)
  let #(turn, claim) =
    agent_support.claimed(support.comparing(context), question)
  assert string.contains(claim, "\"agent\":null")
  #(session, turn)
}

/// As the claim does it, with the right that it has from letting the turn start.
fn at_claim(
  context: Context,
  session: String,
  turn: Turn,
) -> Result(Option(Answering), Stop) {
  let assert Ok(right) = access.right_of(context, session)
  written_agent.at_claim(context, right, session, turn.id, 1)
}

pub fn a_hub_that_compares_reports_answers_as_itself_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let name = support.fresh("a")
  let agent = "company/" <> name
  agent_support.publish(database, "company", name, 1, "", "Help.")
  let #(session, turn) = claimed_elsewhere(context, agent)
  let assert Ok(Some(Answering(version:, ..))) =
    at_claim(context, session, turn)
  assert version == agent <> ":1"
}

/// An engine whose claim is over must not choose the version for the next one.
pub fn a_claim_that_is_over_writes_no_version_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let name = support.fresh("a")
  agent_support.publish(database, "company", name, 1, "", "Help.")
  let #(session, turn) = claimed_elsewhere(context, "company/" <> name)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "release", "release", [])
  let assert Ok(before) = audit.events(database, turn.id)
  assert at_claim(context, session, turn) == Error(Unknown)
  assert audit.events(database, turn.id) == Ok(before)
}

/// The tools that the agent of a turn names whose version has these fields. The
/// check would not publish it today, so a draft with an event in the journal
/// stands in for a version that an earlier hub published.
fn tools_with(fields: String) -> Result(List(String), Stop) {
  use database <- support.with_database
  let context = support.hub(database, None)
  let name = support.fresh("a")
  agent_support.publish(database, "company", name, 1, "", "Help.")
  let #(session, turn) = claimed_elsewhere(context, "company/" <> name)
  let text =
    "---\nname: " <> name <> "\ndescription: Helps.\n" <> fields <> "---\nHelp."
  let store = skill_hub.postgres(database)
  let files = [skill_hub.File("AGENT.md", text)]
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: ["company"],
      scope: "company",
      name:,
      version: 2,
      files:,
      seen: None,
      person: "other",
    )
  let assert Ok(draft) =
    skill_hub.inspect(
      store,
      scopes: ["company"],
      scope: "company",
      name:,
      version: 2,
    )
  let facts =
    dict.from_list([
      #("scope", audit.Code("company")),
      #("name", audit.Code(name)),
      #("version", audit.Number(2)),
      #("sha256", audit.Code(draft.sha256)),
    ])
  let assert Ok(_) =
    audit.record(
      database,
      audit.Event(turn_id: turn.id, kind: written_agent.kind, facts:),
    )
  let found = at_claim(context, session, turn)
  // A later claim of it would end it and give no turn.
  let assert Ok(_) =
    sessions.fail_turn(
      context.turns,
      turn_id: turn.id,
      claim_number: 1,
      code: "over",
    )
  use found <- result.map(found)
  let assert Some(Answering(agent:, ..)) = found
  agent.tools
}

/// A later hub may have renamed or removed a tool. That only takes something
/// away, so the agent works on.
pub fn a_tool_that_is_gone_does_not_stop_an_agent_test() -> Nil {
  assert tools_with("tools: [send, gone, recall]\n") == Ok(["send", "recall"])
}

/// Another try would find the same, so this is no reason to wait.
pub fn a_text_that_the_check_refuses_answers_nothing_test() -> Nil {
  use fields <- list.each(["hosts: [\"?\"]\n", "right: all\n"])
  assert tools_with(fields) == Error(NotThere)
}
