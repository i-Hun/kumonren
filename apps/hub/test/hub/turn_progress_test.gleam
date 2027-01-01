import agent_loop
import gleam/bit_array
import gleam/bytes_tree
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import glisten/transport
import hub/config
import hub/context
import hub/gateway
import hub/live
import hub/send_support as sends
import hub/stalls
import hub/stop_closer
import hub/support
import mist
import pog
import sessions
import shellout
import turn_progress as progress

pub fn a_frozen_turn_warns_even_while_renewals_succeed_test() -> Nil {
  use database <- support.with_database
  let settings =
    dict.from_list(support.settings())
    |> dict.insert("KUMONREN_STALL_WARN_SECONDS", "1")
  let assert Ok(config) = config.read(support.reader(settings))
  let hub =
    context.Context(..support.hub(database, None), stalls: config.stalls)
  let session = support.fresh("frozen")
  let turn = support.claimed(hub, session)
  let renew = fn() {
    let assert #(200, body) =
      support.call(hub, turn, turn.token, "renew", "r", [])
    assert support.text_of(body, "state") == "running"
  }
  renew()
  process.sleep(1100)
  renew()
  let assert Ok(_) = stop_closer.pass(hub)
  renew()
  let assert #(200, body) = support.read(hub, session)
  assert string.contains(body, "\"stall\":")
  assert string.contains(body, "\"reason\":\"no_progress\"")
  assert string.contains(body, "\"controls\":[\"wait\",\"stop\"]")
  assert string.contains(body, "\"step\":\"starting\"")
  assert sessions.stop_turn(hub.turns, session, turn.id)
    == Ok(sessions.StopAsked)
  let assert #(200, _) =
    support.call(hub, turn, turn.token, "stopped", "end", [])
  assert progress.warning(database, turn.id) == Ok(None)
}

pub fn inspect(hub: context.Context, turn: support.Turn, claim: Int) -> Nil {
  assert progress.check(
      hub.database,
      turn.id,
      claim,
      progress.Policy(0, 0, 1, 60),
      stalls.review,
    )
    == Ok(Nil)
}

pub fn write(
  hub: context.Context,
  turn: support.Turn,
  key: String,
  events: List(json.Json),
) -> Nil {
  let assert #(200, _) =
    support.call(hub, turn, turn.token, "events", key, [
      #("events", json.preprocessed_array(events)),
    ])
  Nil
}

fn mark(kind: String) -> json.Json {
  json.object([#("kind", json.string(kind)), #("call_id", json.string("c1"))])
}

pub fn start(tool: String, arguments: String) -> List(json.Json) {
  started(tool, arguments, ["c1"])
}

fn started(
  tool: String,
  arguments: String,
  ids: List(String),
) -> List(json.Json) {
  starting(list.map(ids, fn(id) { #(id, tool, arguments) }))
}

pub fn starting(tools: List(#(String, String, String))) -> List(json.Json) {
  let calls =
    json.array(tools, fn(item) {
      let #(id, tool, arguments) = item
      json.object([
        #("id", json.string(id)),
        #("name", json.string(tool)),
        #("arguments", json.string(arguments)),
      ])
    })
  let marks =
    list.map(tools, fn(item) {
      let id = item.0
      json.object([
        #("kind", json.string("started")),
        #("call_id", json.string(id)),
      ])
    })
  [
    json.object([#("kind", json.string("user")), #("text", json.string("task"))]),
    json.object([
      #("kind", json.string("assistant")),
      #("text", json.string("")),
      #("tool_calls", calls),
    ]),
    ..marks
  ]
}

pub fn result_event(id: String, text: String) -> json.Json {
  json.object([
    #("kind", json.string("tool_result")),
    #("call_id", json.string(id)),
    #("content", json.string(text)),
  ])
}

pub fn a_healthy_command_can_outlast_the_warning_interval_test() -> Nil {
  use db <- support.with_database
  let hub = support.hub(db, None)
  let #(session, turn) = sends.claimed(hub)
  let arguments = "{\"command\":\"sleep 1.2; printf ready\",\"timeout\":10}"
  write(hub, turn, "run", start("bash", arguments))
  let finished = process.new_subject()
  process.spawn(fn() {
    let call = agent_loop.tool_call("c1", "bash", arguments)
    let report =
      agent_loop.run_sandbox_tool(
        fn(command, seconds) {
          let assert Ok(output) =
            shellout.command(
              "timeout",
              [int.to_string(seconds), "bash", "-c", command],
              ".",
              [],
            )
          Ok(agent_loop.sandbox_output(
            output,
            0,
            agent_loop.exited,
            agent_loop.whole,
          ))
        },
        call,
      )
    process.send(finished, report)
  })
  process.sleep(1050)
  assert progress.check(
      db,
      turn.id,
      1,
      progress.Policy(1, 1, 1, 60),
      stalls.review,
    )
    == Ok(Nil)
  let assert #(200, body) = support.read(hub, session)
  assert !string.contains(body, "\"stall\":")
  assert process.receive(finished, 3000)
    == Ok(agent_loop.returned("c1", "ready\n[exit code 0]"))
  write(hub, turn, "result", [result_event("c1", "ready\n[exit code 0]")])
  inspect(hub, turn, 1)
  assert progress.warning(db, turn.id)
    == Ok(Some(progress.Warning("tool_result", "no_progress")))
}

pub fn a_tool_has_its_own_deadline_and_only_new_work_clears_the_warning_test() -> Nil {
  use db <- support.with_database
  let hub = support.hub(db, None)
  let #(session, turn) = sends.claimed(hub)
  let events =
    started("bash", "{\"command\":\"sleep 2\",\"timeout\":2}", ["c1", "c2"])
  write(hub, turn, "run", events)
  inspect(hub, turn, 1)
  assert progress.warning(db, turn.id) == Ok(None)
  process.sleep(2100)
  // A sibling finishing doesn't buy the missing command a second timeout.
  write(hub, turn, "partial", [result_event("c2", "ok")])
  write(hub, turn, "run", events)
  let assert #(200, _) =
    support.call(hub, turn, turn.token, "steering", "poll", [])
  inspect(hub, turn, 1)
  let assert Ok(Some(progress.Warning("bash", "no_progress"))) =
    progress.warning(db, turn.id)
  write(hub, turn, "run", events)
  let assert #(200, body) = support.read(hub, session)
  assert string.contains(body, "\"step\":\"bash\"")
  write(hub, turn, "result", [result_event("c1", "ok")])
  let assert #(200, cleared) = support.read(hub, session)
  assert !string.contains(cleared, "\"stall\":")
  inspect(hub, turn, 1)
  let url = live.serve(hub)
  let assert #(200, _) = live.stop(url, session, turn)
  let events = live.read(url, turn.id, support.access_token, None, 1).events
  assert list.map(events, fn(event) { event.kind })
    |> list.filter(fn(kind) {
      list.contains(["turn.stalled", "turn.progressed"], kind)
    })
    == ["turn.stalled", "turn.progressed", "turn.stalled"]
}

pub fn a_paid_answer_survives_recovery_without_resetting_the_budget_test() -> Nil {
  use db <- support.with_database
  let sent = process.new_subject()
  let provider = support.provider(sent, support.model, fn() { Nil })
  let hub =
    context.Context(..support.hub(db, Some(provider)), turn_request_limit: 1)
  let #(session, old) = sends.claimed(hub)
  let ask = fn(turn: support.Turn, key: String) {
    support.call(
      hub,
      turn,
      turn.token,
      "model-calls",
      key,
      support.model_body(support.model),
    )
  }
  inspect(hub, old, 1)
  let assert Ok(Some(_)) = progress.warning(db, old.id)
  let assert #(200, answer) = ask(old, "m")
  // Even during grace the paid response ends the original incident.
  assert progress.check(
      db,
      old.id,
      1,
      progress.Policy(60, 60, 1, 60),
      stalls.review,
    )
    == Ok(Nil)
  assert progress.warning(db, old.id) == Ok(None)
  inspect(hub, old, 1)
  inspect(hub, old, 1)
  assert support.call(hub, old, old.token, "renew", "r", [])
    == #(409, "{\"error\":\"claim_lost\"}")
  assert support.call(hub, old, old.token, "events", "late", [
      #("events", json.preprocessed_array(start("send", sends.arguments))),
    ])
    == #(409, "{\"error\":\"claim_lost\"}")
  let fresh = sends.resume(hub, session)
  assert fresh.token != old.token
  assert ask(fresh, "m") == #(200, answer)
  assert ask(fresh, "other")
    == #(409, "{\"error\":\"turn_request_limit_reached\"}")
  assert support.count(sent) == 1
}

/// The receiver consumes the POST, then closes the socket before any HTTP reply.
fn receiver(effects: process.Subject(String), lose: Bool) -> gateway.Gateway {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(req: request.Request(mist.Connection)) {
      let assert Ok(body) = mist.read_body(req, 4096)
      let assert Ok(text) = bit_array.to_string(body.body)
      process.send(effects, text)
      case lose {
        True -> {
          let assert Ok(Nil) =
            transport.close(req.body.transport, req.body.socket)
          Nil
        }
        False -> Nil
      }
      response.new(200) |> response.set_body(mist.Bytes(bytes_tree.new()))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  gateway.http("http://127.0.0.1:" <> int.to_string(number))
}

pub fn a_lost_hub_reply_remains_uncertain_after_the_engine_journals_it_test() -> Nil {
  send_and_restart(True, True)
}

pub fn restart_reconciles_one_actual_send_or_pauses_without_a_second_post_test() -> Nil {
  use lose <- list.each([True, False])
  send_and_restart(lose, False)
}

fn send_and_restart(lose: Bool, lost_reply: Bool) -> Nil {
  use db <- support.with_database
  let effects = process.new_subject()
  let gateway = receiver(effects, lose)
  let build = fn() {
    context.Context(..support.hub(db, None), send: Some(gateway))
  }
  let hub = build()
  let #(session, first) = sends.claimed(hub)
  write(hub, first, "start", start("send", sends.arguments))
  let send = fn(hub, turn) { sends.send(hub, turn, "c1", sends.arguments) }
  assert send(hub, first) == sends.waiting
  write(hub, first, "held", [mark("held")])
  let assert #(200, _) = sends.wait(hub, first)
  inspect(hub, first, 1)
  assert progress.warning(db, first.id) == Ok(None)
  let assert [card] = sends.cards(hub, session)
  let assert #(200, _) = sends.answer(hub, session, first.id, card, "approve")
  let old = sends.resume(hub, session)
  write(hub, old, "dispatch", [mark("started")])
  let assert #(200, reply) = send(hub, old)
  case lost_reply {
    True -> {
      // The hub response never reached sending.request. The engine commits
      // its own diagnosis and moves on to a different journal step.
      let report =
        "outcome unknown: the hub did not answer, so it may or may not have been done. Check what happened before you make a new call"
      write(hub, old, "report", [result_event("c1", report)])
      write(hub, old, "input", [
        json.object([
          #("kind", json.string("user")),
          #("text", json.string("check")),
        ]),
      ])
    }
    False -> Nil
  }
  inspect(hub, old, 2)
  let restarted = build()
  let assert #(200, warning) = support.read(restarted, session)
  assert string.contains(warning, case lost_reply {
    True -> "\"step\":\"input\""
    False -> "\"step\":\"send\""
  })
  inspect(restarted, old, 2)
  assert send(restarted, old) == #(409, "{\"error\":\"claim_lost\"}")
  case lose {
    True -> {
      assert support.text_of(reply, "state") == "unknown"
      let assert #(200, body) = support.read(build(), session)
      assert string.contains(body, "\"reason\":\"outcome_unknown\"")
      assert string.contains(body, "\"controls\":[\"stop\"]")
      assert support.states(restarted, session) == [sessions.Waiting]
      assert sessions.stop_turn(restarted.turns, session, old.id)
        == Ok(sessions.StoppedNow)
    }
    False -> {
      let next = sends.resume(restarted, session)
      assert sends.content(send(restarted, next)) == "sent"
    }
  }
  let assert [post] = sends.received(effects)
  assert string.contains(post, "\"text\":\"hello\"")
}

pub fn the_check_after_an_answer_has_the_time_of_a_command_test() -> Nil {
  use db <- support.with_database
  let hub = support.hub(db, None)
  let #(_, turn) = sends.claimed(hub)
  write(hub, turn, "reply", [
    json.object([#("kind", json.string("user")), #("text", json.string("task"))]),
    json.object([
      #("kind", json.string("assistant")),
      #("text", json.string("Done")),
      #("tool_calls", json.preprocessed_array([])),
    ]),
  ])
  inspect(hub, turn, 1)
  assert progress.warning(db, turn.id) == Ok(None)
  // Time for the sandbox to start and for the command to run its limit.
  let assert Ok(found) =
    pog.query(
      "select (protected_until > now() + interval '9 minutes')
       from sessions.turn where turn_id = $1",
    )
    |> pog.parameter(pog.text(turn.id))
    |> pog.returning(decode.at([0], decode.bool))
    |> pog.execute(db)
  assert found.rows == [True]
}
