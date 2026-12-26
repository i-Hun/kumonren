//// A turn against a scripted hub.

import engine/fake_hub
import engine/hub_client.{type Call}
import engine/model_profile
import engine/turn
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string

fn claimed(reports: List(String)) -> hub_client.Turn {
  hub_client.Turn(
    check: None,
    script: None,
    own_instructions: "",
    vision: hub_client.TextOnly,
    agent: None,
    profile: model_profile.Guided,
    id: "t1",
    token: "turn-token",
    model: "m",
    reports:,
    claim_seconds: 60,
    question: "Compare",
    tools: [],
    sandbox: None,
  )
}

/// Keeps the journal in memory, replies by route, and reports each call but
/// those about the journal: they are tested in `recovery_test`.
fn hub(
  calls: Subject(Call),
  reply: fn(String, Call) -> fake_hub.Reply,
) -> hub_client.Send {
  let kept = fake_hub.start(fn(_, _) { fake_hub.no_reply })
  fn(call: Call) {
    case fake_hub.action(call) {
      "events" | "history" | "context" | "steering" -> kept.send(call)
      action -> {
        process.send(calls, call)
        reply(action, call)
      }
    }
  }
}

fn received(calls: Subject(Call)) -> List(Call) {
  case process.receive(calls, within: 0) {
    Ok(call) -> [call, ..received(calls)]
    Error(Nil) -> []
  }
}

fn keys(calls: List(Call)) -> List(String) {
  list.map(calls, fn(call) { call.key })
}

fn output(content: String, names: List(String)) -> fake_hub.Reply {
  let calls =
    json.array(names, fn(name) {
      json.object([
        #("id", json.string("call-" <> name)),
        #("name", json.string("atlas.read")),
        #("arguments", json.string("{\"report\":\"" <> name <> "\"}")),
      ])
    })
  let text =
    json.object([#("content", json.string(content)), #("tool_calls", calls)])
    |> json.to_string
  Ok(#(200, json.to_string(json.object([#("output", json.string(text))]))))
}

const answer =
  "{\"deltas\":[],\"aggregates\":[{\"name\":\"total_sessions_delta\",\"unit\":\"sessions\",\"value_a\":1,\"value_b\":1,\"value\":0,\"delta_pct\":0}],\"draft\":\"private note\"}"

fn honest(action: String, call: Call) -> fake_hub.Reply {
  case action, call.key {
    "model-calls", "model-1" -> output("", ["a", "b"])
    "model-calls", _ -> output(answer, [])
    "tool-calls", _ -> Ok(#(200, "{\"content\":\"{}\"}"))
    _, _ -> Ok(#(200, "{\"state\":\"done\"}"))
  }
}

pub fn a_turn_reads_both_reports_and_finishes_with_the_draft_apart_test() -> Nil {
  let calls = process.new_subject()
  assert fake_hub.run(hub(calls, honest), claimed(["a", "b"])) == turn.Answered
  let made = received(calls)
  assert keys(made) == ["model-1", "tool", "tool", "model-2", "finish"]
  assert list.all(made, fn(call) { call.token == "turn-token" })
  let assert Ok(finish) = list.last(made)
  assert string.contains(finish.body, "\"private_draft\":\"private note\"")
  assert !string.contains(finish.body, "\"check\"")
  let assert [_, _, _, second, _] = made
  assert string.contains(second.body, "tool_call_id")
}

pub fn an_unknown_outcome_of_the_provider_fails_the_turn_test() -> Nil {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, _) {
      case action {
        "model-calls" -> Ok(#(502, "{\"error\":\"outcome_unknown\"}"))
        _ -> Ok(#(200, "{}"))
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"]))
    == turn.Failed("model_unavailable")
  let made = received(calls)
  // The model is not asked a second time: that could pay twice.
  assert keys(made) == ["model-1", "fail"]
}

pub fn a_turn_over_its_limit_ends_with_the_code_of_the_hub_test() -> Nil {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, _) {
      case action {
        "model-calls" -> Ok(#(409, "{\"error\":\"turn_limit_reached\"}"))
        _ -> Ok(#(200, "{}"))
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"]))
    == turn.Failed("turn_limit_reached")
  let assert [asked, failed] = received(calls)
  assert asked.key == "model-1"
  assert failed.key == "fail"
  assert failed.body == "{\"code\":\"turn_limit_reached\"}"
}

pub fn a_refused_answer_fails_the_turn_test() -> Nil {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, call) {
      case action {
        "finish" -> Ok(#(422, "{\"error\":\"invalid_citation\"}"))
        _ -> honest(action, call)
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"]))
    == turn.Failed("answer_refused")
  let assert Ok(last) = list.last(received(calls))
  assert string.contains(last.body, "answer_refused")
}

pub fn an_answer_after_a_lost_claim_is_not_failed_test() -> Nil {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, call) {
      case action {
        "finish" -> Ok(#(409, "{\"error\":\"claim_lost\"}"))
        _ -> honest(action, call)
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"])) == turn.ClaimLost
  assert list.drop(keys(received(calls)), 4) == ["finish"]
}

pub fn a_turn_without_reports_may_be_lost_too_test() -> Nil {
  let send = fn(_) { Ok(#(409, "{\"error\":\"claim_lost\"}")) }
  assert fake_hub.run(send, claimed([])) == turn.ClaimLost
}

pub fn a_lost_finish_is_repeated_with_the_same_key_test() -> Nil {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, call) {
      case action {
        "finish" -> fake_hub.no_reply
        _ -> honest(action, call)
      }
    })
  let turn = hub_client.Turn(..claimed(["a", "b"]), claim_seconds: 3)
  assert fake_hub.run(send, turn) == turn.Unconfirmed
  let finishes =
    list.filter(keys(received(calls)), fn(key) { key != "renew" })
    |> list.drop(4)
  assert list.length(finishes) > 3
  assert list.unique(finishes) == ["finish"]
}

pub fn a_turn_with_one_report_asks_no_model_test() -> Nil {
  let calls = process.new_subject()
  assert fake_hub.run(hub(calls, honest), claimed(["a"]))
    == turn.Failed("no_reports")
  assert keys(received(calls)) == ["fail"]
}

fn then(replies: List(fake_hub.Reply)) -> fn() -> fake_hub.Reply {
  let ready = process.new_subject()
  process.spawn(fn() {
    let requests = process.new_subject()
    process.send(ready, requests)
    answer_next(requests, replies)
  })
  let assert Ok(requests) = process.receive(ready, within: 5000)
  fn() {
    let reply = process.new_subject()
    process.send(requests, reply)
    let assert Ok(value) = process.receive(reply, within: 5000)
    value
  }
}

fn answer_next(
  requests: Subject(Subject(fake_hub.Reply)),
  replies: List(fake_hub.Reply),
) -> Nil {
  case process.receive(requests, within: 5000) {
    Ok(reply) ->
      case replies {
        [next, ..rest] -> {
          process.send(reply, next)
          answer_next(requests, rest)
        }
        [] -> {
          process.send(reply, fake_hub.no_reply)
          answer_next(requests, [])
        }
      }
    Error(Nil) -> Nil
  }
}

pub fn an_already_requested_model_call_is_repeated_with_the_same_key_and_body_test() -> Nil {
  let calls = process.new_subject()
  let replies =
    then([
      Ok(#(409, "{\"error\":\"already_requested\"}")),
      output("", ["a", "b"]),
    ])
  let send =
    hub(calls, fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" -> replies()
        _, _ -> honest(action, call)
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"])) == turn.Answered
  let made = received(calls)
  assert keys(made)
    == ["model-1", "model-1", "tool", "tool", "model-2", "finish"]
  let assert [first, second, ..] = made
  assert first.path == second.path
  assert first.key == second.key
  assert first.body == second.body
}

pub fn an_already_requested_answer_model_call_is_repeated_too_test() -> Nil {
  let calls = process.new_subject()
  let replies =
    then([
      Ok(#(409, "{\"error\":\"already_requested\"}")),
      output(answer, []),
    ])
  let send =
    hub(calls, fn(action, call) {
      case action, call.key {
        "model-calls", "model-2" -> replies()
        _, _ -> honest(action, call)
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"])) == turn.Answered
  assert keys(received(calls))
    == ["model-1", "tool", "tool", "model-2", "model-2", "finish"]
}

pub fn an_already_requested_model_call_gives_up_at_the_timeout_test() -> Nil {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, _) {
      case action {
        "model-calls" -> Ok(#(409, "{\"error\":\"already_requested\"}"))
        _ -> Ok(#(200, "{}"))
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"]))
    == turn.Failed("already_requested")
  let made = received(calls)
  let model_calls =
    list.filter(made, fn(call) { string.ends_with(call.path, "/model-calls") })
  assert list.length(model_calls) == 631
  let assert [first, ..] = model_calls
  assert list.all(model_calls, fn(call) {
    call.path == first.path && call.key == first.key && call.body == first.body
  })
  let assert Ok(last) = list.last(made)
  assert last.key == "fail"
}

/// The hub was killed while the call waited: the same key and body go again.
pub fn a_model_call_without_a_reply_is_repeated_with_the_same_key_and_body_test() -> Nil {
  let calls = process.new_subject()
  let replies =
    then([fake_hub.no_reply, fake_hub.no_reply, output("", ["a", "b"])])
  let send =
    hub(calls, fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" -> replies()
        _, _ -> honest(action, call)
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"])) == turn.Answered
  let made = received(calls)
  assert keys(made)
    == ["model-1", "model-1", "model-1", "tool", "tool", "model-2", "finish"]
  let assert [first, second, ..] = made
  assert first.path == second.path
  assert first.body == second.body
}

/// The hub was too busy to begin: it sent nothing, so the same call goes again.
pub fn a_model_call_that_a_busy_hub_refused_is_repeated_test() -> Nil {
  let calls = process.new_subject()
  let busy = Ok(#(503, "{\"error\":\"try_again\"}"))
  let replies = then([busy, busy, output("", ["a", "b"])])
  let send =
    hub(calls, fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" -> replies()
        _, _ -> honest(action, call)
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"])) == turn.Answered
  let made = received(calls)
  assert keys(made)
    == ["model-1", "model-1", "model-1", "tool", "tool", "model-2", "finish"]
  let assert [first, second, third, ..] = made
  assert first == second && second == third
}

/// Asking again would change nothing.
pub fn a_hub_without_a_provider_is_not_asked_again_test() -> Nil {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, _) {
      case action {
        "model-calls" -> Ok(#(503, "{\"error\":\"provider_not_configured\"}"))
        _ -> Ok(#(200, "{}"))
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"]))
    == turn.Failed("model_unavailable")
  assert keys(received(calls)) == ["model-1", "fail"]
}

pub fn a_definite_refusal_does_not_repeat_a_model_call_test() -> Nil {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, _) {
      case action {
        "model-calls" -> Ok(#(409, "{\"error\":\"claim_lost\"}"))
        _ -> Ok(#(200, "{}"))
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"])) == turn.ClaimLost
  assert keys(received(calls)) == ["model-1"]

  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, _) {
      case action {
        "model-calls" -> Ok(#(409, "{\"error\":\"budget_exhausted\"}"))
        _ -> Ok(#(200, "{}"))
      }
    })
  assert fake_hub.run(send, claimed(["a", "b"]))
    == turn.Failed("budget_exhausted")
  assert keys(received(calls)) == ["model-1", "fail"]
}

pub fn claim_tells_apart_a_turn_nothing_and_no_reply_test() -> Nil {
  let claim = fn(reply) { hub_client.claim(fn(_) { reply }, "token", "k") }
  let body =
    "{\"turn_id\":\"t1\",\"question\":\"Compare\",\"model\":\"m\",\"tools\":[],\"token\":\"turn-token\",\"reports\":[\"a\",\"b\"],\"claim_seconds\":60,\"sandbox\":null,\"model_profile\":\"guided\"}"
  assert claim(Ok(#(200, body))) == hub_client.Claimed(claimed(["a", "b"]))
  // A profile that this engine does not know is no turn it may work on.
  assert claim(Ok(#(200, string.replace(body, "guided", "careful"))))
    == hub_client.Unknown
  assert claim(Ok(#(204, ""))) == hub_client.NothingToClaim
  assert claim(fake_hub.no_reply) == hub_client.Unknown
  assert claim(Ok(#(401, "{\"error\":\"unauthorized\"}")))
    == hub_client.ClaimRefused("unauthorized")
}

pub fn a_claim_says_whose_files_are_in_the_sandbox_test() -> Nil {
  let claim = fn(home) {
    let body =
      "{\"turn_id\":\"t1\",\"question\":\"q\",\"model\":\"m\",\"tools\":[],\"token\":\"k\",\"reports\":[],\"claim_seconds\":60,\"model_profile\":\"free\",\"sandbox\":{\"url\":\"http://launcher\",\"name\":\"t-t1\",\"key\":\"s\",\"home\":\""
      <> home
      <> "\"}}"
    case hub_client.claim(fn(_) { Ok(#(200, body)) }, "token", "k") {
      hub_client.Claimed(hub_client.Turn(sandbox: Some(sandbox), ..)) ->
        Some(sandbox.home)
      hub_client.Claimed(hub_client.Turn(sandbox: None, ..))
      | hub_client.NothingToClaim
      | hub_client.Unknown
      | hub_client.ClaimRefused(_) -> None
    }
  }
  assert claim("kept") == Some(hub_client.Kept)
  assert claim("one_turn") == Some(hub_client.OneTurn)
  assert claim("main_busy") == Some(hub_client.MainBusy)
  // An engine that does not know what it finds there must not guess.
  assert claim("other") == None
}
