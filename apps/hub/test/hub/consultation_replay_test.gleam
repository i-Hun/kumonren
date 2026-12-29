//// The actual engine routes, including the extra usage.sent between the two
//// parent requests. Offline replay must consume only the parent answers.

import delegation
import gleam/bool
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/agent_support
import hub/answer
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/history_wire
import hub/replay
import hub/replay/run
import hub/support
import hub/team_board_support as board
import identity
import models
import usage

fn personal(world: board.World, provider: models.Provider) -> Context {
  Context(..world.context, provider: Some(provider))
  |> support.in_sandbox(support.fresh("consult"))
}

fn ask(context: Context, turn: support.Turn, scope: String) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", support.fresh("send"), [
    #("call_id", json.string("c")),
    #("tool", json.string("ask_agent")),
    #(
      "arguments",
      json.string(
        "{\"agent\":\"" <> scope <> "/expert\",\"question\":\"Two plus two?\"}",
      ),
    ),
  ])
}

pub fn disabled_delegation_blocks_even_a_signed_ask_agent_grant_test() -> Nil {
  use world <- board.with_world
  let scope = "team/" <> world.team
  agent_support.publish(world.database, scope, "expert", 1, "", "Calculate.")
  agent_support.publish(
    world.database,
    scope,
    "caller",
    1,
    "tools: [ask_agent]\ndelegation: disabled\n",
    "Consult.",
  )
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = personal(world, provider)
  let #(turn, claim) =
    agent_support.asked(context, support.fresh("disabled"), scope <> "/caller")
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  assert !list.contains(split.tools(claim), "ask_agent")
  assert !identity.allows_tool(grant, "ask_agent")
  assert ask(context, turn, scope).0 == 403

  // A valid token issued by an older hub is not enough to override the caller.
  let assert Ok(token) =
    identity.issue_turn_token(
      context.turn_key,
      context.clock,
      identity.Grant(..grant, tools: ["ask_agent"]),
      60,
    )
  let assert #(200, body) = ask(context, support.Turn(..turn, token:), scope)
  assert string.contains(body, "not asked")
  assert usage.turn_used(world.database, turn.id, "") == Ok(#(0, 0))
  assert support.count(sends) == 0
  split.finish(context, turn, "Done")
}

pub fn a_blocked_consultation_does_not_keep_a_dead_engine_alive_test() -> Nil {
  use world <- board.with_world
  let scope = "team/" <> world.team
  agent_support.publish(world.database, scope, "expert", 1, "", "Calculate.")
  let started = process.new_subject()
  let provider =
    models.provider(fn(_) {
      process.send(started, process.self())
      process.sleep(3000)
      Ok(models.Answer(
        support.model,
        "{\"content\":\"Late answer\",\"tool_calls\":[],\"cut\":false}",
        100,
        10,
        0,
        0,
      ))
    })
  let context = personal(world, provider)
  let short = Context(..context, claim_seconds: 1)
  let turn = support.claimed(short, support.fresh("lease"))
  let result = process.new_subject()
  process.spawn(fn() { process.send(result, ask(short, turn, scope)) })
  let assert Ok(pid) = process.receive(started, within: 2000)
  // No engine heartbeat. A new engine must claim while the provider is blocked.
  process.sleep(1100)
  let key = support.fresh("replacement")
  let assert #(200, body) = support.claim(context, key)
  let next =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      key,
    )
  assert next.id == turn.id
  assert next.token != turn.token
  let assert Ok(#(_, old)) = process.receive(result, within: 1000)
  assert !process.is_alive(pid)
  assert !string.contains(old, "Late answer")
  let assert #(200, repeated) = ask(context, next, scope)
  assert support.text_of(repeated, "state") == "unknown"
  assert process.receive(started, within: 0) == Error(Nil)
  let assert Ok(#(_, 1)) = usage.turn_used(world.database, turn.id, "")
  split.finish(context, next, "Done")
}

pub fn a_context_refusal_is_a_tool_result_not_a_parent_retry_test() -> Nil {
  use world <- board.with_world
  let scope = "team/" <> world.team
  agent_support.publish(world.database, scope, "expert", 1, "", "Calculate.")
  let sends = process.new_subject()
  let provider =
    models.provider(fn(_) {
      process.send(sends, Nil)
      Error(models.Interrupted(models.ContextOverflow))
    })
  let context = personal(world, provider)
  let turn = support.claimed(context, support.fresh("refusal"))
  let assert #(200, body) = ask(context, turn, scope)
  assert string.contains(body, "question exceeds the model context")
  assert ask(context, turn, scope) == #(200, body)
  assert process.receive(sends, 0) == Ok(Nil)
  assert process.receive(sends, 0) == Error(Nil)
  split.finish(context, turn, "Done")
}

pub fn an_expired_child_cannot_start_a_reserved_send_test() -> Nil {
  expire_child(BeforeSend)
}

pub fn a_new_claim_publishes_a_saved_but_unpublished_answer_once_test() -> Nil {
  expire_child(AfterSave)
}

type Boundary {
  BeforeSend
  AfterSave
}

/// Advance only the signing clock at an exact durable boundary, not a sleep.
/// A new engine must recover the paid answer, never the expired authority.
fn expire_child(at: Boundary) -> Nil {
  use world <- board.with_world
  let scope = "team/" <> world.team
  agent_support.publish(world.database, scope, "expert", 1, "", "Calculate.")
  let sends = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      Ok(models.Answer(
        support.model,
        "{\"content\":\"Four\",\"tool_calls\":[],\"cut\":false}",
        100,
        10,
        0,
        0,
      ))
    })
  let context = personal(world, provider)
  let session = support.fresh("expiry")
  let turn = support.claimed(context, session)
  let id = delegation.consultation_id(turn.id, "c")
  let now = context.clock.now()
  let clock =
    identity.clock(fn() {
      let expired = case at {
        BeforeSend -> {
          let assert Ok(#(_, count)) =
            usage.turn_used(world.database, turn.id, "")
          count > 0
        }
        AfterSave -> {
          let assert Ok(saved) = context.answers.find(id)
          saved != None
        }
      }
      case expired {
        True -> now + 61
        False -> now
      }
    })
  let first = ask(Context(..context, clock:), turn, scope)
  assert !string.contains(first.1, "Four")
  let assert #(200, _) =
    support.call(context, turn, turn.token, "release", "release", [])
  let #(next, _) = agent_support.claimed(context, "Compare " <> session)
  let repeated = ask(context, next, scope)
  case at {
    BeforeSend -> {
      assert !string.contains(repeated.1, "Four")
      assert support.count(sends) == 0
    }
    AfterSave -> {
      assert string.contains(repeated.1, "Four")
      assert support.count(sends) == 1
      assert usage.turn_used(world.database, next.id, "") == Ok(#(120, 1))
    }
  }
  split.finish(context, next, "Done")
}

pub fn a_consultation_is_a_tool_result_not_a_parent_completion_test() -> Nil {
  round_trip(False)
}

pub fn an_interrupted_consultation_replays_as_a_tool_error_test() -> Nil {
  round_trip(True)
}

fn round_trip(interrupt: Bool) -> Nil {
  use world <- board.with_world
  let scope = "team/" <> world.team
  agent_support.publish(world.database, scope, "math", 1, "", "Calculate.")
  let arguments =
    json.to_string(
      json.object([
        #("agent", json.string(scope <> "/math")),
        #("question", json.string("Two plus two?")),
      ]),
    )
  let call = history.ToolCall("a", "ask_agent", arguments)
  let calls =
    json.preprocessed_array([
      json.object([
        #("id", json.string(call.id)),
        #("name", json.string(call.name)),
        #("arguments", json.string(arguments)),
      ]),
    ])
  let sends = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      use <- bool.guard(
        interrupt && string.starts_with(request.request_id, "consult/"),
        Error(models.Interrupted(models.Lost("connection"))),
      )
      let #(text, tools) = case request.request_id {
        "consult/" <> _ -> #("Four", json.preprocessed_array([]))
        id ->
          case string.ends_with(id, "/model-1") {
            True -> #("", calls)
            False -> #("done", json.preprocessed_array([]))
          }
      }
      let output =
        json.to_string(
          json.object([
            #("content", json.string(text)),
            #("reasoning", json.string("")),
            #("tool_calls", tools),
            #("cut", json.bool(False)),
          ]),
        )
      Ok(models.Answer(support.model, output, 100, 10, 0, 0))
    })
  let context = personal(world, provider)
  let turn = support.claimed(context, support.fresh("replay"))
  let send = fn(action, key, fields) {
    let assert #(200, body) =
      support.call(context, turn, turn.token, action, key, fields)
    body
  }
  let save = fn(key, events, metadata) {
    let assert Ok(meta) = json.parse(metadata, answer.tree_decoder())
    let rows = list.map(events, fn(event) { history.Recorded(0, event) })
    send("events", key, [
      #("events", history_wire.journal(rows)),
      #("replay", meta),
    ])
  }
  let said = history.Said
  let _ =
    save(
      "journal-0",
      [said(history.System("rules")), said(history.User("task"))],
      "{\"kind\":\"opening\",\"profile\":\"personal\",\"reports\":[],\"model\":\"synthetic-model\",\"request_limit\":3,\"context_window\":0,\"max_output_tokens\":0,\"tools\":[{\"name\":\"ask_agent\",\"description\":\"Consult\",\"parameters\":\"{}\",\"exclusive\":true}]}",
    )
  let _ = send("model-calls", "model-1", support.model_body(support.model))
  let _ =
    save(
      "journal-2",
      [said(history.ModelReply("", "", [call]))],
      "{\"kind\":\"completion\",\"number\":1,\"max_output_tokens\":0,\"finish\":\"tool_use\"}",
    )
  let _ = save("journal-3", [history.CallStarted("a")], "{\"kind\":\"record\"}")
  let reply =
    send("send", "send", [
      #("call_id", json.string(call.id)),
      #("tool", json.string(call.name)),
      #("arguments", json.string(arguments)),
    ])
  let content = support.text_of(reply, "content")
  let outcome = case interrupt {
    True -> {
      assert string.contains(content, "outcome unknown")
      "errored"
    }
    False -> {
      assert string.contains(content, "Four")
      "returned"
    }
  }
  let _ =
    save(
      "journal-4",
      [said(history.ToolResult("a", content, None))],
      "{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"a\",\"outcome\":\""
        <> outcome
        <> "\"}]}",
    )
  let _ = send("model-calls", "model-2", support.model_body(support.model))
  let _ =
    save(
      "journal-5",
      [said(history.ModelReply("done", "", []))],
      "{\"kind\":\"completion\",\"number\":2,\"max_output_tokens\":0,\"finish\":\"stop\"}",
    )
  let _ =
    send("finish", "finish", [
      #("answer", json.string("{\"text\":\"done\"}")),
      #("private_draft", json.string("")),
    ])
  assert replay.saved(world.database, turn.id) == Ok(run.Finished)
  let assert Ok(#(cost, 3)) = usage.turn_used(world.database, turn.id, "")
  case interrupt {
    True -> {
      assert cost > 360
    }
    False -> {
      assert cost == 360
    }
  }
  assert support.count(sends) == 3
}
