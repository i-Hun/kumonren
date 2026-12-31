//// How long the engine goes on asking a hub that gives no clear answer.

import agent_loop
import engine/fake_hub
import engine/hub_client.{type Call, type Send}
import engine/model_profile
import ffi
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None}

const busy = Ok(#(503, "{\"error\":\"try_again\"}"))

fn claimed(claim_seconds: Int) -> hub_client.Turn {
  hub_client.Turn(
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: [],
    claim_seconds:,
    question: "Compare",
    tools: [],
    sandbox: None,
    profile: model_profile.Guided,
    vision: hub_client.TextOnly,
    agent: None,
    check: None,
    script: None,
    own_instructions: "",
    delegation: None,
    worktree: None,
  )
}

/// A hub that is busy for some time and reports every call.
fn busy_for(ms: Int, calls: Subject(Call), answer: fake_hub.Reply) -> Send {
  let until = ffi.monotonic_ms() + ms
  fn(call) {
    process.send(calls, call)
    case ffi.monotonic_ms() >= until {
      True -> answer
      False -> busy
    }
  }
}

fn received(calls: Subject(Call)) -> List(Call) {
  case process.receive(calls, 0) {
    Ok(call) -> [call, ..received(calls)]
    Error(Nil) -> []
  }
}

/// Three tries in two seconds lost the answer.
pub fn a_finished_answer_survives_a_busy_hub_test() -> Nil {
  let calls = process.new_subject()
  let send = busy_for(5000, calls, Ok(#(200, "{}")))
  let answer = hub_client.Answer("{}", "")
  assert hub_client.finish(send, claimed(60), answer, check: None) == Ok(Nil)
  let calls = received(calls)
  assert list.length(list.unique(calls)) == 1
  // The pauses grow: a busy hub is not asked every second.
  assert list.length(calls) <= 4
}

pub fn a_hub_that_stays_busy_is_given_up_with_the_lease_test() -> Nil {
  let calls = process.new_subject()
  let send = busy_for(60_000, calls, Ok(#(200, "{}")))
  let started = ffi.monotonic_ms()
  assert hub_client.fail(send, claimed(3), "budget")
    == Error(agent_loop.unavailable())
  let waited = ffi.monotonic_ms() - started
  assert waited >= 2800 && waited < 5000
}

pub fn the_hub_says_when_the_claim_is_lost_test() -> Nil {
  let calls = process.new_subject()
  let lost = Ok(#(409, "{\"error\":\"claim_lost\"}"))
  let send = busy_for(100, calls, lost)
  assert hub_client.release(send, claimed(60))
    == Error(agent_loop.denied("claim_lost"))
}
