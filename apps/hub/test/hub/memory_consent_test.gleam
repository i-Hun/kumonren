//// When the agent has to ask before it remembers: something from outside has
//// reached the conversation.

import agent_loop as loop
import gleam/json
import gleam/list
import gleam/option.{None}
import history.{type Event, ModelReply, Said, ToolCall, ToolResult}
import hub/memory_consent

fn called(calls: List(#(String, String))) -> Event {
  let calls =
    calls
    |> list.map(fn(call) { ToolCall(id: call.0, name: call.1, arguments: "{}") })
  Said(ModelReply(text: "", reasoning: "", tool_calls: calls))
}

fn result(call_id: String, content: String) -> Event {
  Said(ToolResult(call_id:, content:, image: None))
}

fn after(tool: String, content: String) -> Bool {
  memory_consent.outside([called([#("c", tool)]), result("c", content)])
}

const own =
  "{\"id\":\"m-1\",\"from\":\"you\",\"date\":\"2026-12-24\",\"text\":\"a\"}"

const of_team =
  "{\"id\":\"m-2\",\"from\":\"team/web\",\"date\":\"2026-12-24\",\"text\":\"b\"}"

pub fn words_of_the_person_and_of_the_model_are_not_from_outside_test() -> Nil {
  assert !memory_consent.outside([])
  assert !memory_consent.outside([
    Said(history.System("rules")),
    Said(history.User("hello")),
    Said(ModelReply(text: "hi", reasoning: "", tool_calls: [])),
    called([#("c", "send")]),
    history.CallStarted("c"),
  ])
}

pub fn the_result_of_any_other_tool_is_from_outside_test() -> Nil {
  use tool <- list.each([
    "send", "call_tool", "find_tools", "bash", "read", "skills", "read_result",
    "session_search", "ask_agent",
  ])
  assert after(tool, "text")
}

pub fn what_remember_answers_is_not_from_outside_test() -> Nil {
  assert !after("remember", "remembered, id: m-1")
}

fn scheduled(arguments: String, content: String) -> Bool {
  let call = ToolCall(id: "c", name: "schedule", arguments:)
  let reply = ModelReply(text: "", reasoning: "", tool_calls: [call])
  memory_consent.outside([Said(reply), result("c", content)])
}

const empty_list = "It is now 2026-12-24T10:00:00Z."

const stored = "\n1f \"Disk\": once\n  prompt: Look at the disk."

pub fn what_a_change_of_schedules_answers_is_not_from_outside_test() -> Nil {
  assert !scheduled("{\"action\":\"add\"}", "scheduled, id: 1")
  assert !scheduled("{\"action\":\"add\"}", "not scheduled: too_many_triggers")
  assert !scheduled("{\"action\":\"remove\",\"id\":\"1\"}", "removed")
  assert !scheduled("{\"action\":\"list\"}", empty_list)
}

/// A stored prompt or script can have been written without a question, after
/// something from outside.
pub fn a_list_with_stored_schedules_is_from_outside_test() -> Nil {
  assert scheduled("{\"action\":\"list\"}", empty_list <> stored)
}

pub fn a_schedule_call_that_cannot_be_read_is_from_outside_test() -> Nil {
  use arguments <- list.each([
    "{}",
    "{\"action\":1}",
    "list",
    "{\"action\":\"x\"}",
  ])
  assert scheduled(arguments, empty_list <> stored)
}

pub fn what_conversation_mode_answers_is_not_from_outside_test() -> Nil {
  assert !after("conversation_mode", "not recorded")
}

pub fn a_recall_of_own_records_alone_is_not_from_outside_test() -> Nil {
  assert !after("recall", "[" <> own <> "]")
  assert !after("recall", "[" <> own <> "," <> own <> "]")
  assert !after("recall", "nothing found")
}

pub fn repeated_recall_preserves_the_evidence_for_consent_test() -> Nil {
  let tools = [loop.shared_tool("recall", "Recall", json.object([]))]
  let config = loop.turn_config(tools, 2, 0, 0)
  let calls = list.map(["a", "b", "c"], loop.tool_call(_, "recall", "{}"))
  let start = loop.said(loop.assistant_message("", "", calls))
  use #(raw, outside) <- list.each([
    #("nothing found", False),
    #("[" <> own <> "]", False),
    #("[" <> of_team <> "]", True),
    #("[" <> own, True),
    #(memory_consent.unavailable, False),
    #(memory_consent.query_shape, False),
  ])
  let ports =
    loop.turn_ports(
      complete: fn(_) { Ok(loop.completion("done", "", [], loop.stopped)) },
      record: fn(_, _, _) { Ok(Nil) },
      execute: fn(batch) {
        list.map(batch, fn(call) { loop.returned(call.id, raw) })
      },
      control: loop.continue_turn,
      steering: fn() { Ok([]) },
      steer_policy: loop.skip_batches,
    )
  let turn = loop.run_turn(ports, config, [start])
  let assert [_, third, ..] = list.reverse(turn.entries)
  let assert Ok(content) =
    loop.read_entry(
      third,
      said: loop.read_message(
        _,
        system: fn(_) { Error(Nil) },
        user: fn(_) { Error(Nil) },
        assistant: fn(_, _, _) { Error(Nil) },
        tool_result: fn(_, text, _) { Ok(text) },
      ),
      dispatched: fn(_) { Error(Nil) },
      held: fn(_) { Error(Nil) },
    )
  assert after("recall", content) == outside
  assert third == loop.said(loop.tool_result_message("c", raw, None))
}

/// The hub wrote these itself. Nothing but the exact words counts so.
pub fn the_own_answers_of_recall_are_not_from_outside_test() -> Nil {
  let answers = [memory_consent.unavailable, memory_consent.query_shape]
  use answer <- list.each(answers)
  assert !after("recall", answer)
  assert after("recall", answer <> " ")
  assert after("recall", "error: " <> answer)
  assert after("bash", answer)
}

/// A file that a person sent reaches the model through such a tool.
pub fn what_the_tools_of_files_give_is_from_outside_test() -> Nil {
  use tool <- list.each(["get_file", "send_file", "view_image", "call_tools"])
  assert after(tool, "the person can download a.txt, 1 bytes")
}

pub fn any_other_recall_is_from_outside_test() -> Nil {
  assert after("recall", "[" <> of_team <> "]")
  assert after("recall", "[" <> own <> "," <> of_team <> "]")
  // What does not parse counts.
  assert after("recall", "[{\"text\":\"a\"}]")
  assert after("recall", "error: tool_denied")
  assert after("recall", "[" <> own)
}

/// A model may give the same id to calls of different replies.
pub fn a_result_belongs_to_the_last_call_with_its_id_test() -> Nil {
  assert memory_consent.outside([
    called([#("c", "remember")]),
    result("c", "remembered"),
    called([#("c", "bash")]),
    result("c", "text"),
  ])
  assert !memory_consent.outside([
    called([#("c", "recall"), #("d", "remember")]),
    result("c", "nothing found"),
    result("d", "remembered"),
  ])
  assert memory_consent.outside([result("nobody", "text")])
}

pub fn project_files_in_a_note_are_from_outside_test() -> Nil {
  let note =
    history.project_context_opening
    <> "\n\n"
    <> history.outside_data_opening
    <> " of the project.)\n## AGENTS.md"
  assert memory_consent.outside([Said(history.User(note))])
  assert history.own_words(note) == ""
}
