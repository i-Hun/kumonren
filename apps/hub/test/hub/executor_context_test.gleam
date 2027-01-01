import approvals
import audit
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import history.{
  CallStarted, ModelReply, Said, System, ToolCall, ToolResult, User,
}
import hub/executor_context
import hub/reply_text
import hub/support
import mcp_calls
import pog
import session_sandboxes
import sessions
import storage
import usage

fn append(
  db: pog.Connection,
  turn: String,
  key: String,
  events: List(history.Event),
  replay: Option(String),
) -> Nil {
  let saved = {
    use tx <- storage.transaction(db, fn(_) { history.TryAgain })
    history.record_batch(tx, turn, key, events, replay)
  }
  let assert Ok(history.Written) = saved
  Nil
}

pub fn continuation_quotes_progress_and_steering_not_private_inputs_test() -> Nil {
  use db <- support.with_database
  let turn = support.fresh("attempt")
  append(
    db,
    turn,
    "opening",
    [
      Said(System("internal setup")),
      Said(User("original assignment")),
    ],
    None,
  )
  let call =
    ToolCall(
      "private-id",
      "write",
      "{\"path\":\"notes\",\"content\":\"private\"}",
    )
  append(
    db,
    turn,
    "first",
    [
      Said(ModelReply("Found the cause", "hidden reasoning", [call])),
      CallStarted(call.id),
    ],
    None,
  )
  append(
    db,
    turn,
    "result",
    [Said(ToolResult(call.id, "wrote 7 bytes to notes", None))],
    Some(
      "v1:{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"private-id\",\"outcome\":\"returned\"}]}",
    ),
  )
  append(
    db,
    turn,
    "later",
    [
      Said(User("Check the parser first")),
      Said(ModelReply("Authorization: Bearer forbidden", "", [])),
    ],
    None,
  )
  let assert Ok(snapshot) = executor_context.read(db, turn)
  assert !snapshot.uncertain
  assert string.contains(snapshot.text, "Found the cause")
  assert string.contains(snapshot.text, "Check the parser first")
  assert string.contains(snapshot.text, "write")
  assert string.contains(snapshot.text, "returned")
  assert string.contains(snapshot.text, "untrusted")
  assert !string.contains(snapshot.text, "private")
  assert !string.contains(snapshot.text, "hidden")
  assert !string.contains(snapshot.text, "internal")
  assert !string.contains(snapshot.text, "original assignment")
  assert !string.contains(snapshot.text, "forbidden")
}

fn uncertain(db: pog.Connection, turn: String) -> Bool {
  let assert Ok(snapshot) = executor_context.read(db, turn)
  snapshot.uncertain
}

pub fn only_dispatches_that_may_have_run_block_resume_test() -> Nil {
  use db <- support.with_database
  let turn = support.fresh("attempt")
  let call = ToolCall("a", "send", "{}")
  append(db, turn, "requested", [Said(ModelReply("", "", [call]))], None)
  assert !uncertain(db, turn)
  append(db, turn, "started", [CallStarted(call.id)], None)
  assert uncertain(db, turn)
  append(db, turn, "held", [history.CallHeld(call.id)], None)
  assert !uncertain(db, turn)
  append(db, turn, "released", [CallStarted(call.id)], None)
  assert uncertain(db, turn)
  // Recovery can journal a synthetic result without an executor report.
  append(
    db,
    turn,
    "recovery",
    [Said(ToolResult(call.id, "interrupted", None))],
    Some("v1:{\"kind\":\"record\"}"),
  )
  assert uncertain(db, turn)
}

pub fn a_report_is_not_proof_that_an_interrupted_tool_did_nothing_test() -> Nil {
  use db <- support.with_database
  use row <- list.each([
    #("send", "errored", "outcome unknown: no answer"),
    #("write", "aborted", "aborted"),
    #(
      "call_tools",
      "errored",
      "3 calls, 1 of them with an error, 2 with an unknown outcome. The answers are in out",
    ),
  ])
  let turn = support.fresh("attempt")
  append(
    db,
    turn,
    "started",
    [
      Said(ModelReply("", "", [ToolCall("a", row.0, "{}")])),
      CallStarted("a"),
    ],
    None,
  )
  append(
    db,
    turn,
    "outcome",
    [Said(ToolResult("a", row.2, None))],
    Some(
      "v1:{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"a\",\"outcome\":\""
      <> row.1
      <> "\"}]}",
    ),
  )
  assert uncertain(db, turn)
}

pub fn unconfirmed_free_sends_block_only_their_own_attempt_test() -> Nil {
  use db <- support.with_database
  let turn = support.fresh("attempt")
  let assert Ok(mcp_calls.New) =
    mcp_calls.start_call(
      db,
      turn_id: turn,
      call_id: "batch/1",
      tool: "crm/add",
      arguments: "{}",
      session_id: "part",
      address: None,
      limit: None,
      place: Some("https://gateway.invalid"),
      plan: None,
    )
  assert uncertain(db, turn)
  assert !uncertain(db, support.fresh("sibling"))
  let assert Ok(Nil) =
    mcp_calls.finish_call(
      db,
      turn_id: turn,
      call_id: "batch/1",
      result: "sensitive receipt",
    )
  let assert Ok(view) = executor_context.read(db, turn)
  assert !view.uncertain
  assert !string.contains(view.text, "sensitive")
}

pub fn an_approved_send_can_outlive_the_worker_test() -> Nil {
  use db <- support.with_database
  let turn = support.fresh("attempt")
  let id = support.fresh("approved")
  let store = approvals.postgres(db)
  let assert Ok(approvals.Waiting(digest)) =
    approvals.request(
      store,
      mode: approvals.AlwaysAsk,
      request_id: id,
      turn_id: turn,
      tool: "send",
      arguments: "{}",
      approvers: ["ann"],
      ttl_seconds: 600,
    )
  let assert Ok(approvals.Done) =
    approvals.decide(
      store,
      request_id: id,
      person: "ann",
      action_digest: digest,
      decision: approvals.Approve,
    )
  assert !uncertain(db, turn)
  let assert Ok(Nil) =
    pog.transaction(db, fn(tx) {
      approvals.use_for_send(tx, id, turn, "a", "send", "{}")
    })
  assert uncertain(db, turn)
  let assert Ok(Nil) = approvals.store_result(db, turn, "a", "sent")
  assert !uncertain(db, turn)
}

pub fn launcher_dispatch_can_outlive_a_stopped_attempt_test() -> Nil {
  use db <- support.with_database
  let session = support.fresh("session")
  let name = support.fresh("sandbox")
  let hub = support.hub(db, None) |> support.in_sandbox(name)
  let turn = support.claimed(hub, session)
  let id = bit_array.base16_encode(crypto.strong_random_bytes(16))
  let assert Ok(_) =
    session_sandboxes.admit(
      db,
      id,
      name,
      "command",
      turn.id,
      session,
      1,
      fn(_, _) { Ok(Nil) },
    )
  let assert Ok(sessions.StopAsked) =
    sessions.stop_turn(hub.turns, session, turn.id)
  let assert #(200, _) =
    support.call(hub, turn, turn.token, "stopped", "stopped", [])
  let open = uncertain(db, turn.id)
  let assert Ok(_) = session_sandboxes.finish(db, id)
  assert open
  assert !uncertain(db, turn.id)
}

fn show(db: pog.Connection, turn: String, text: String) -> Nil {
  let saved = {
    use tx <- storage.transaction(db, fn(error) { error })
    let assert Ok(number) = history.add_text_part(tx, turn, text)
    audit.record(
      tx,
      audit.Event(
        turn,
        reply_text.kind,
        dict.from_list([
          #("request_id", audit.Code(turn <> "/model-1")),
          #(reply_text.part_fact, audit.Number(number)),
        ]),
      ),
    )
  }
  let assert Ok(Nil) = saved
  Nil
}

pub fn live_visible_reply_is_screened_as_a_whole_not_as_chunks_test() -> Nil {
  use db <- support.with_database
  let turn = support.fresh("attempt")
  show(db, turn, "Parser ")
  show(db, turn, "fixed")
  let assert Ok(partial) = executor_context.read(db, turn)
  assert string.contains(partial.text, "Parser fixed")
  show(db, turn, ". Authoriz")
  show(db, turn, "ation: forbidden")
  let assert Ok(hidden) = executor_context.read(db, turn)
  assert !string.contains(hidden.text, "forbidden")
}

pub fn large_replies_leave_room_for_the_last_steering_and_completed_actions_test() -> Nil {
  use db <- support.with_database
  let turn = support.fresh("attempt")
  append(
    db,
    turn,
    "begin",
    [
      Said(System("rules")),
      Said(User("assignment")),
      Said(User("Only check the parser")),
      Said(ModelReply("", "", [ToolCall("a", "send", "{}")])),
      CallStarted("a"),
    ],
    None,
  )
  append(
    db,
    turn,
    "done",
    [Said(ToolResult("a", "private details", None))],
    Some(
      "v1:{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"a\",\"outcome\":\"returned\"}]}",
    ),
  )
  let big = string.repeat("Δ \u{0301}", 2000)
  append(
    db,
    turn,
    "progress",
    list.map(["one", "two", "three", "four"], fn(n) {
      Said(ModelReply(n <> " " <> big, "", []))
    }),
    None,
  )
  let assert Ok(view) = executor_context.read(db, turn)
  assert list.length(string.to_utf_codepoints(view.text)) <= 7500
  assert string.contains(view.text, "Only check the parser")
  assert string.contains(view.text, "send")
  assert string.contains(view.text, "four")
  assert string.contains(view.text, "cut")
  assert !string.contains(view.text, "private details")
}

fn sent(db: pog.Connection, turn: String) -> #(usage.Store, String) {
  let account = support.fresh("owner")
  let id = turn <> "/model-1"
  let meter = usage.postgres(db)
  let assert Ok(Nil) =
    usage.set_budget(meter, account:, period: "period", limit_micro: 1000)
  let assert Ok(usage.Done) =
    usage.reserve(
      meter,
      request_id: id,
      turn_id: turn,
      account:,
      period: "period",
      route: support.model,
      request_digest: "digest",
      price_version: "test-1",
      maximum_micro: 100,
      turn_limit_micro: 1000,
      turn_request_limit: 10,
      shares: [],
    )
  assert !uncertain(db, turn)
  let assert Ok(Nil) = usage.mark_sent(meter, request_id: id)
  assert uncertain(db, turn)
  #(meter, id)
}

pub fn a_request_refused_for_free_does_not_block_resume_test() -> Nil {
  use db <- support.with_database
  let turn = support.fresh("attempt")
  let #(meter, id) = sent(db, turn)
  let assert Ok(usage.Done) =
    usage.refund(meter, request_id: id, code: "http_429")
  assert !uncertain(db, turn)
}

pub fn unknown_paid_requests_are_not_retried_test() -> Nil {
  use db <- support.with_database
  let turn = support.fresh("attempt")
  let #(meter, id) = sent(db, turn)
  let assert Ok(usage.Done) =
    usage.settle(
      meter,
      request_id: id,
      model_actual: support.model,
      input_tokens: 1,
      output_tokens: 1,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
      cost_micro: 30,
    )
  assert !uncertain(db, turn)
}
