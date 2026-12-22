//// A turn against a scripted hub.

import engine/hub_client.{type Call}
import engine/turn
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/string

fn claimed(reports: List(String)) -> hub_client.Turn {
  hub_client.Turn(
    id: "t1",
    token: "turn-token",
    model: "m",
    reports:,
    claim_seconds: 60,
  )
}

/// Replies by route, and reports each call.
fn hub(
  calls: Subject(Call),
  reply: fn(String, Call) -> Result(#(Int, String), Nil),
) -> hub_client.Send {
  fn(call: Call) {
    process.send(calls, call)
    case string.split(call.path, "/") |> list.last {
      Ok(action) -> reply(action, call)
      Error(Nil) -> Error(Nil)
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

fn output(content: String, names: List(String)) -> Result(#(Int, String), Nil) {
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

fn honest(action: String, call: Call) -> Result(#(Int, String), Nil) {
  case action, call.key {
    "model-calls", "model-1" -> output("", ["a", "b"])
    "model-calls", _ -> output(answer, [])
    "tool-calls", _ -> Ok(#(200, "{\"content\":\"{}\"}"))
    _, _ -> Ok(#(200, "{\"state\":\"done\"}"))
  }
}

pub fn a_turn_reads_both_reports_and_finishes_with_the_draft_apart_test() {
  let calls = process.new_subject()
  assert turn.run(hub(calls, honest), claimed(["a", "b"])) == turn.Answered
  let made = received(calls)
  assert keys(made) == ["model-1", "tool", "tool", "model-2", "finish"]
  assert list.all(made, fn(call) { call.token == "turn-token" })
  let assert Ok(finish) = list.last(made)
  assert string.contains(finish.body, "\"private_draft\":\"private note\"")
  let assert [_, _, _, second, _] = made
  assert string.contains(second.body, "tool_call_id")
}

pub fn an_unknown_outcome_of_the_provider_fails_the_turn_test() {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, _) {
      case action {
        "model-calls" -> Ok(#(502, "{\"error\":\"outcome_unknown\"}"))
        _ -> Ok(#(200, "{}"))
      }
    })
  assert turn.run(send, claimed(["a", "b"])) == turn.Failed("model_unavailable")
  let made = received(calls)
  // The model is not asked a second time: that could pay twice.
  assert keys(made) == ["model-1", "fail"]
}

pub fn a_turn_over_its_limit_ends_with_the_code_of_the_hub_test() {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, _) {
      case action {
        "model-calls" -> Ok(#(409, "{\"error\":\"turn_limit_reached\"}"))
        _ -> Ok(#(200, "{}"))
      }
    })
  assert turn.run(send, claimed(["a", "b"]))
    == turn.Failed("turn_limit_reached")
  let assert [asked, failed] = received(calls)
  assert asked.key == "model-1"
  assert failed.key == "fail"
  assert failed.body == "{\"code\":\"turn_limit_reached\"}"
}

pub fn a_refused_answer_fails_the_turn_test() {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, call) {
      case action {
        "finish" -> Ok(#(422, "{\"error\":\"invalid_citation\"}"))
        _ -> honest(action, call)
      }
    })
  assert turn.run(send, claimed(["a", "b"])) == turn.Failed("answer_refused")
  let assert Ok(last) = list.last(received(calls))
  assert string.contains(last.body, "answer_refused")
}

pub fn an_answer_after_a_lost_claim_is_not_failed_test() {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, call) {
      case action {
        "finish" -> Ok(#(409, "{\"error\":\"claim_lost\"}"))
        _ -> honest(action, call)
      }
    })
  assert turn.run(send, claimed(["a", "b"])) == turn.ClaimLost
  assert list.drop(keys(received(calls)), 4) == ["finish"]
}

pub fn a_turn_without_reports_may_be_lost_too_test() {
  let send = fn(_) { Ok(#(409, "{\"error\":\"claim_lost\"}")) }
  assert turn.run(send, claimed([])) == turn.ClaimLost
}

pub fn a_lost_finish_is_repeated_with_the_same_key_test() {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action, call) {
      case action {
        "finish" -> Error(Nil)
        _ -> honest(action, call)
      }
    })
  assert turn.run(send, claimed(["a", "b"])) == turn.Unconfirmed
  assert list.drop(keys(received(calls)), 4) == ["finish", "finish", "finish"]
}

pub fn a_turn_without_two_reports_asks_no_model_test() {
  let calls = process.new_subject()
  assert turn.run(hub(calls, honest), claimed([])) == turn.Failed("no_reports")
  assert keys(received(calls)) == ["fail"]
}

pub fn claim_tells_apart_a_turn_nothing_and_no_reply_test() {
  let claim = fn(reply) { hub_client.claim(fn(_) { reply }, "token", "k") }
  let body =
    "{\"turn_id\":\"t1\",\"question\":\"q\",\"model\":\"m\",\"tools\":[],\"token\":\"turn-token\",\"reports\":[\"a\",\"b\"],\"claim_seconds\":60}"
  assert claim(Ok(#(200, body))) == hub_client.Claimed(claimed(["a", "b"]))
  assert claim(Ok(#(204, ""))) == hub_client.NothingToClaim
  assert claim(Error(Nil)) == hub_client.Unknown
  assert claim(Ok(#(401, "{\"error\":\"unauthorized\"}")))
    == hub_client.ClaimRefused("unauthorized")
}
