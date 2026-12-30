//// The export of ended turns, from the routes of the hub over PostgreSQL to a
//// receiver.

import audit
import ffi
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleam/time/duration
import gleam/time/timestamp
import hub/collector
import hub/support
import hub/traces/ended_turns
import hub/traces/exporter.{
  Broken, Exporter, GivenUp, GivenUpAfterPartialRejection, NotTaken,
  NothingWaits, Pass, ReceiverAway, Sent, WaitsForPrice,
}
import hub/traces/settings.{TextsLeftOut, TextsSent}
import hub/traces/synthetic
import pog
import storage

pub fn one_turn_gives_one_trace_test() -> Nil {
  use database <- support.with_database
  ended_turns.forget_others(database)
  let context = ended_turns.hub(database)
  let turn =
    ended_turns.done(context, ended_turns.direct(context), ended_turns.plain)
  let running = support.claimed(context, support.fresh("traced"))

  let #(pass, bodies) = ended_turns.received(database, TextsLeftOut)
  assert pass.end == NothingWaits
  assert ended_turns.fates(pass, [turn, running]) == [Sent]
  assert ended_turns.traces_of(bodies, running) == []
  let assert [[root, first, second, tool, invented]] =
    ended_turns.traces_of(bodies, turn)
  assert root.name == "invoke_agent"
  assert synthetic.attribute(root, "kumonren.outcome") == Some("done")
  assert synthetic.attribute(root, "kumonren.turn.input_tokens") == Some("#200")
  assert synthetic.attribute(root, "kumonren.turn.output_tokens") == Some("#20")
  let assert Ok([#(_, cost)]) = context.turn_costs([turn.id])
  assert cost.settled_micro == 240
  assert synthetic.attribute(root, "kumonren.turn.cost_micro")
    == Some("#" <> int.to_string(cost.settled_micro))
  list.each([first, second], fn(call) {
    assert call.name == "chat " <> support.model
    assert synthetic.attribute(call, "kumonren.outcome") == Some("answered")
    assert synthetic.attribute(call, "gen_ai.usage.input_tokens")
      == Some("#100")
    assert synthetic.attribute(call, "gen_ai.usage.output_tokens")
      == Some("#10")
    assert synthetic.attribute(call, "kumonren.cost_micro") == Some("#120")
  })
  assert tool.name == "execute_tool atlas.read"
  assert synthetic.attribute(tool, "kumonren.outcome") == Some("returned")
  assert synthetic.attribute(invented, "kumonren.outcome") == Some("skipped")
  // In the order in which it happened, inside the turn.
  let times = [
    root.started,
    first.started,
    first.ended,
    tool.started,
    tool.ended,
    second.started,
    second.ended,
    root.ended,
  ]
  assert times == list.sort(times, int.compare)

  let #(again, bodies) = ended_turns.received(database, TextsLeftOut)
  assert ended_turns.fates(again, [turn]) == []
  assert ended_turns.traces_of(bodies, turn) == []
}

pub fn texts_leave_only_with_the_setting_test() -> Nil {
  use database <- support.with_database
  ended_turns.forget_others(database)
  let context = ended_turns.hub(database)
  let said =
    ended_turns.Said(
      system: "marker-system",
      question: "marker-question",
      reasoning: "marker-reasoning",
      arguments: "{\"q\":\"marker-arguments\"}",
      invented: "marker-tool",
      result: "marker-result",
      answer: "marker-answer",
      private_draft: "marker-draft",
    )
  let run = fn() {
    ended_turns.done(context, ended_turns.direct(context), said)
  }
  let turn = run()
  let #(_, bodies) = ended_turns.received(database, TextsLeftOut)
  let assert [[_, _, _, tool, invented]] = ended_turns.traces_of(bodies, turn)
  assert tool.name == "execute_tool atlas.read"
  assert invented.name == "execute_tool other"
  assert !list.any(bodies, string.contains(_, "marker"))
  // The person named the session `traced-N`.
  assert !list.any(bodies, string.contains(_, "traced"))

  let turn = run()
  let #(_, bodies) = ended_turns.received(database, TextsSent)
  let assert [[root, _, last, tool, _]] = ended_turns.traces_of(bodies, turn)
  assert synthetic.messages(root, "gen_ai.input.messages")
    == [#("user", "marker-question")]
  assert synthetic.messages(last, "gen_ai.output.messages")
    == [#("assistant", "marker-answer")]
  assert synthetic.attribute(tool, "gen_ai.tool.call.arguments")
    == Some("{\"q\":\"marker-arguments\"}")
  assert synthetic.attribute(tool, "gen_ai.tool.call.result")
    == Some("marker-result")
  use hidden <- list.each([
    "marker-system", "marker-reasoning", "marker-draft", "marker-tool",
  ])
  assert !list.any(bodies, string.contains(_, hidden))
}

/// A turn whose failure has no code cannot be built. The next one is sent.
pub fn broken_records_hold_up_no_other_turn_test() -> Nil {
  use database <- support.with_database
  ended_turns.forget_others(database)
  let broken = support.fresh("broken")
  let assert Ok(Nil) =
    audit.record_final(database, audit.Event(broken, "turn.failed", dict.new()))
  let whole = support.fresh("whole")
  let assert Ok(Nil) =
    audit.record_final(database, audit.Event(whole, "turn.done", dict.new()))
  let exporter = ended_turns.exporter(database, TextsLeftOut, fn(_) { Ok(Nil) })
  assert exporter.pass(exporter)
    == Pass([#(broken, Broken), #(whole, Sent)], NothingWaits)
}

pub fn only_a_refusal_of_the_trace_itself_gives_it_up_test() -> Nil {
  use database <- support.with_database
  ended_turns.forget_others(database)
  let pass_with = fn(answer) {
    let turn = support.fresh("status")
    let assert Ok(Nil) =
      audit.record_final(database, audit.Event(turn, "turn.done", dict.new()))
    let pass =
      exporter.pass(
        ended_turns.exporter(database, TextsLeftOut, fn(_) { answer }),
      )
    let assert [#(sent, fate)] = pass.turns
    assert sent == turn
    #(fate, pass.end)
  }
  list.each([400, 413], fn(status) {
    assert pass_with(Error(collector.Refused(status)))
      == #(GivenUp(status), NothingWaits)
  })
  list.each([301, 401, 404, 429, 500, 503], fn(status) {
    assert pass_with(Error(collector.Refused(status)))
      == #(NotTaken(collector.Refused(status)), ReceiverAway)
  })
  assert pass_with(Error(collector.NoAnswer))
    == #(NotTaken(collector.NoAnswer), ReceiverAway)
  assert pass_with(Error(collector.PartialRejection))
    == #(GivenUpAfterPartialRejection, NothingWaits)
}

pub fn an_unknown_price_holds_the_trace_for_five_minutes_test() -> Nil {
  use database <- support.with_database
  ended_turns.forget_others(database)
  let context = ended_turns.hub(database)
  let bodies = process.new_subject()
  let after = fn(seconds) {
    let turn = ended_turns.with_an_unknown_price(context)
    let now = fn() {
      timestamp.add(timestamp.system_time(), duration.seconds(seconds))
    }
    let post = fn(body) { Ok(process.send(bodies, body)) }
    let pass =
      exporter.pass(Exporter(database:, texts: TextsLeftOut, post:, now:))
    #(turn, ended_turns.fates(pass, [turn]))
  }
  assert after(240).1 == [WaitsForPrice]
  assert process.receive(bodies, within: 0) == Error(Nil)
  let #(turn, fates) = after(301)
  assert fates == [Sent]
  let assert Ok(body) = process.receive(bodies, within: 0)
  let assert [[root, call]] = ended_turns.traces_of([body], turn)
  assert synthetic.attribute(root, "kumonren.outcome") == Some("failed")
  assert synthetic.attribute(root, "error.type") == Some("model_unknown")
  assert synthetic.attribute(call, "kumonren.outcome") == Some("unknown")
}

pub fn a_pass_without_a_database_ends_test() -> Nil {
  let assert Ok(pool) =
    storage.pool(
      process.new_name("closed_port"),
      "postgres://nobody:none@127.0.0.1:1/none",
      1,
    )
  let assert Ok(started) = pog.start(pool)
  let exporter =
    ended_turns.exporter(started.data, TextsLeftOut, fn(_) { Ok(Nil) })
  assert exporter.pass(exporter) == Pass([], exporter.DatabaseAway)
  process.send_exit(started.pid)
}

/// For EUnit: a test that ends with `_test_` gives its own time limit, in
/// seconds, which gleeunit multiplies by ten.
pub type Limited {
  Timeout(seconds: Int, run: fn() -> Nil)
}

/// This one waits until the leases of its turns run out, for a minute.
pub fn a_bad_receiver_delays_no_turn_and_loses_no_trace_test_() -> Limited {
  use <- Timeout(15)
  use database <- support.with_database
  ended_turns.forget_others(database)
  let context = ended_turns.hub(database)
  let direct = ended_turns.direct(context)
  let run = fn(call) { ended_turns.done(context, call, ended_turns.plain) }
  // The database has one connection: a pass that kept it would stop the hub.
  let timed = fn(turn, action, key, body) {
    let start = ffi.monotonic_ms()
    let answer = direct(turn, action, key, body)
    assert ffi.monotonic_ms() - start < 5000
    answer
  }
  let is_done = fn(turn: support.Turn) {
    let assert Ok(events) = audit.events(database, turn.id)
    list.any(events, fn(item) { item.event.kind == "turn.done" })
  }
  let tries = process.new_subject()
  let start = fn(url) {
    let post = fn(body) {
      let sent = collector.http(url, 60_000)(body)
      process.send(tries, sent)
      sent
    }
    let exporter = ended_turns.exporter(database, TextsLeftOut, post)
    let assert Ok(actor) = exporter.start(exporter, period_ms: 20)
    actor.pid
  }
  let stop = fn(pid) {
    process.unlink(pid)
    process.kill(pid)
  }

  // It takes the first trace and does not answer while the next turn runs.
  let requests = process.new_subject()
  let #(url, server) = ended_turns.receiver(requests)
  let held = run(direct)
  let actor = start(url)
  let assert Ok(#(body, answer)) = process.receive(requests, within: 10_000)
  let assert [_] = ended_turns.traces_of([body], held)
  let during = run(timed)
  assert is_done(during)
  assert process.receive(requests, within: 0) == Error(Nil)
  stop(actor)
  process.send(answer, 503)
  assert process.receive(tries, within: 5000)
    == Ok(Error(collector.Refused(503)))

  // Nobody listens there.
  let actor = start("http://127.0.0.1:1/v1/traces")
  let unheard = run(timed)
  assert is_done(unheard)
  // `during` and `unheard`, each once: they are leased now.
  assert process.receive(tries, within: 5000) == Ok(Error(collector.NoAnswer))
  assert process.receive(tries, within: 5000) == Ok(Error(collector.NoAnswer))
  stop(actor)

  let given_up = run(direct)
  let refuse = fn(_) { Error(collector.Refused(400)) }
  let pass = exporter.pass(ended_turns.exporter(database, TextsLeftOut, refuse))
  assert ended_turns.fates(pass, [held, during, unheard, given_up])
    == [GivenUp(400)]
  let taken = run(direct)
  let unpriced = ended_turns.with_an_unknown_price(context)
  let turns = [held, during, unheard, given_up, taken, unpriced]
  let #(pass, bodies) = ended_turns.received(database, TextsLeftOut)
  assert ended_turns.fates(pass, turns) == [Sent, WaitsForPrice]
  let assert [_] = bodies

  // The receiver is back, and the leases run out. Only what it never took
  // arrives.
  process.sleep(61_000)
  let #(_, bodies) = ended_turns.received(database, TextsLeftOut)
  let sent = list.map(turns, ended_turns.traces_of(bodies, _))
  assert list.map(sent, list.length) == [1, 1, 1, 0, 0, 0]
  let #(pass, _) = ended_turns.received(database, TextsLeftOut)
  assert ended_turns.fates(pass, turns) == []
  process.unlink(server)
  process.send_exit(server)
}
