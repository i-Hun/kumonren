//// Observe result dispatch against a sandbox and a Hub that keeps the journal.

import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string

const command = "make test"

const lost = Ok(#(409, "{\"error\":\"claim_lost\"}"))

const checked_card =
  hub_client.Turn(
    ..personal_script.claimed,
    check: Some(hub_client.Check(command, 300)),
    tools: ["card_blocked"],
  )

pub fn an_accepted_card_block_skips_the_fresh_result_command_test() -> Nil {
  let #(end, commands, calls) =
    with_card(True, fn(hub, sandbox, seen) {
      let end = personal_script.run_turn(hub.send, sandbox, checked_card)
      #(end, personal_script.received(seen), hub.calls())
    })
  assert end == turn.Answered
  let assert [declaration] = calls_for(calls, "send")
  assert string.contains(declaration.body, "\"tool\":\"card_blocked\"")
  assert commands == []
  let assert [finish] = calls_for(calls, "finish")
  assert !string.contains(finish.body, "\"check\"")
}

pub fn a_replayed_final_journal_does_not_run_the_blocked_result_command_test() -> Nil {
  let #(first, end, commands, replay) =
    with_card(True, fn(hub, sandbox, seen) {
      let first =
        personal_script.run_turn(
          fn(call) {
            case fake_hub.action(call) {
              "finish" -> lost
              _ -> hub.send(call)
            }
          },
          sandbox,
          checked_card,
        )
      let count = list.length(hub.calls())
      let _ = personal_script.received(seen)
      let next = hub_client.Turn(..checked_card, token: "next-claim-token")
      let end = personal_script.run_turn(hub.send, sandbox, next)
      #(
        first,
        end,
        personal_script.received(seen),
        list.drop(hub.calls(), count),
      )
    })
  assert first == turn.ClaimLost
  assert end == turn.Answered
  assert calls_for(replay, "model-calls") == []
  assert calls_for(replay, "send") == []
  assert commands == []
  let assert [finish] = calls_for(replay, "finish")
  assert !string.contains(finish.body, "\"check\"")
}

pub fn an_unblocked_card_still_runs_its_result_command_test() -> Nil {
  let #(end, commands, calls) =
    with_card(False, fn(hub, sandbox, seen) {
      let end = personal_script.run_turn(hub.send, sandbox, checked_card)
      #(end, personal_script.received(seen), hub.calls())
    })
  assert end == turn.Answered
  assert commands == [command]
  let assert [finish] = calls_for(calls, "finish")
  assert string.contains(
    finish.body,
    "\"check\":{\"exit_code\":0,\"output\":\"green\"}",
  )
}

pub fn claims_without_both_powers_can_finish_on_an_older_hub_test() -> Nil {
  list.each(
    [
      #(hub_client.Turn(..checked_card, tools: []), [command]),
      #(hub_client.Turn(..checked_card, check: None), []),
    ],
    fn(example) {
      let #(claimed, expected) = example
      let #(end, commands) =
        with_card(False, fn(hub, sandbox, seen) {
          let end =
            personal_script.run_turn(
              with_precheck(hub, Ok(#(404, ""))),
              sandbox,
              claimed,
            )
          #(end, personal_script.received(seen))
        })
      assert end == turn.Answered
      assert commands == expected
    },
  )
}

pub fn an_unconfirmed_block_lookup_cannot_run_or_report_a_check_test() -> Nil {
  list.each(
    [
      fake_hub.no_reply,
      Ok(#(503, "{\"error\":\"try_again\"}")),
      Ok(#(200, "{\"state\":\"done\"}")),
      Ok(#(404, "")),
    ],
    fn(reply) {
      let #(end, commands, calls) = precheck_ends(reply)
      assert commands == []
      assert end == turn.Unconfirmed
      assert calls_for(calls, "finish") == []
      assert calls_for(calls, "fail") == []
    },
  )
}

pub fn a_lost_or_stopped_claim_cannot_run_a_result_command_test() -> Nil {
  list.each(
    [
      #(lost, turn.ClaimLost, 0),
      #(personal_script.turn_stopped, turn.Stopped, 1),
    ],
    fn(example) {
      let #(reply, expected, stopped) = example
      let #(end, commands, calls) = precheck_ends(reply)
      assert commands == []
      assert end == expected
      assert calls_for(calls, "finish") == []
      assert list.length(calls_for(calls, "stopped")) == stopped
    },
  )
}

fn precheck_ends(
  reply: fake_hub.Reply,
) -> #(turn.End, List(String), List(hub_client.Call)) {
  with_card(False, fn(hub, sandbox, seen) {
    let end =
      personal_script.run_turn(with_precheck(hub, reply), sandbox, checked_card)
    let commands =
      personal_script.received(seen)
      |> list.filter(fn(text) { text == command })
    #(end, commands, hub.calls())
  })
}

fn with_precheck(hub: fake_hub.Hub, reply: fake_hub.Reply) -> hub_client.Send {
  fn(call) {
    case fake_hub.action(call) {
      "pre-check" -> reply
      _ -> hub.send(call)
    }
  }
}

fn calls_for(
  calls: List(hub_client.Call),
  action: String,
) -> List(hub_client.Call) {
  list.filter(calls, fn(call) { fake_hub.action(call) == action })
}

fn with_card(
  declares: Bool,
  work: fn(fake_hub.Hub, launcher.Launcher, process.Subject(String)) -> a,
) -> a {
  let seen = process.new_subject()
  let sandbox =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.printed("green")
    })
  let hub =
    fake_hub.start(fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" if declares ->
          personal_script.asks("card_blocked", [#("reason", "No access")])
        "model-calls", _ -> personal_script.says("I moved three files.")
        "send", _ ->
          Ok(#(
            200,
            "{\"state\":\"done\",\"content\":\"The card will be blocked with the first reason when this turn ends.\"}",
          ))
        "pre-check", _ if declares -> Ok(#(200, "{\"blocked\":true}"))
        "pre-check", _ -> Ok(#(200, "{\"blocked\":false}"))
        "renew", _ -> personal_script.renewed
        "finish", _ | "stopped", _ -> Ok(#(200, "{\"state\":\"done\"}"))
        _, _ -> panic as "unexpected Hub request"
      }
    })
  let value = work(hub, sandbox.launcher, seen)
  process.kill(hub.pid)
  process.kill(sandbox.pid)
  value
}
