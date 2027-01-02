//// The outgoing engine's answer arrives after its replacement has paid for
//// a different answer. Only the journal tells which one the loop used.

import agent_loop
import audit
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import history
import hub/answer
import hub/context.{type Context, Context}
import hub/history_wire
import hub/replay
import hub/replay/divergence.{type Divergence, Divergence}
import hub/replay/run
import hub/replay_examples as examples
import hub/support.{type Turn, Turn}
import models
import sessions
import usage

pub fn a_stopped_turn_has_no_unused_answer_after_a_paid_race_test() -> Nil {
  assert replay_race(Stopped) == Ok(run.Interrupted(3))
}

pub fn replay_uses_the_new_answer_when_the_old_one_arrived_late_test() -> Nil {
  assert replay_race(Later) == Ok(run.Finished)
}

pub fn replay_uses_the_original_answer_if_that_is_what_was_journaled_test() -> Nil {
  assert replay_race(First) == Ok(run.Finished)
}

pub fn replay_rejects_a_journal_that_neither_attempt_produced_test() -> Nil {
  let assert Error(Divergence(2, divergence.OtherEntry(..))) =
    replay_race(Neither)
  Nil
}

pub fn replay_does_not_discard_a_paid_answer_for_another_step_test() -> Nil {
  let assert Error(Divergence(_, divergence.AnswerLeft)) = replay_race(Extra)
  Nil
}

type Journal {
  Stopped
  First
  Later
  Neither
  Extra
}

fn ask(context: Context, turn: Turn, key: String, text: String) -> String {
  let input =
    "{\"messages\":"
    <> agent_loop.messages_json([agent_loop.user_message(text)])
    <> "}"
  let assert #(200, body) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      key,
      support.model_body_with(support.model, input),
    )
  support.text_of(body, "output")
}

fn journal(
  context: Context,
  turn: Turn,
  position: Int,
  batch: history.Batch,
) -> Int {
  let assert "v1:" <> metadata = batch.replay
  let assert Ok(input) = json.parse(metadata, answer.tree_decoder())
  let events = list.map(batch.events, fn(event) { history.Recorded(0, event) })
  let assert #(200, _) =
    support.call(
      context,
      turn,
      turn.token,
      "events",
      "journal-" <> int.to_string(position),
      [
        #("events", history_wire.journal(events)),
        #("replay", input),
      ],
    )
  position + list.length(events)
}

fn replay_race(saved: Journal) -> Result(run.Outcome, Divergence) {
  use database <- support.with_database
  let assert #([opening, reply, marks, results, final], [step, done]) =
    examples.fixture(examples.Success)
  // Same text and reasoning; the tool calls distinguish the answers, and
  // their duplicate raw ids are normalized only by the loop.
  let other = string.replace(step.output, "read", "write")
  let #(old, new) = case saved {
    First -> #(step.output, other)
    Later | Extra | Stopped -> #(other, step.output)
    Neither -> #(other, string.replace(step.output, "read", "search"))
  }
  let provider =
    models.provider(fn(request) {
      let output = case string.ends_with(request.request_id, "/model-1/2") {
        True -> new
        False -> done.output
      }
      Ok(models.Answer(support.model, output, 100, 10, 0, 0))
    })
  let context = support.hub(database, Some(provider))
  support.drain(context)
  let session = support.fresh("replay-race")
  let first = support.claimed(context, session)
  let position = journal(context, first, 0, opening)
  let takeover = process.new_subject()
  let outgoing =
    models.provider(fn(_) {
      let assert #(200, _) =
        support.call(context, first, first.token, "release", "release", [])
      let key = support.fresh("claim")
      let assert #(200, body) = support.claim(context, key)
      assert support.text_of(body, "turn_id") == first.id
      let next =
        Turn(..first, token: support.text_of(body, "token"), claim_key: key)
      assert ask(context, next, "model-1", "new") == new
      process.send(takeover, next)
      Ok(models.Answer(support.model, old, 100, 10, 0, 0))
    })
  let previous = Context(..context, provider: Some(outgoing))
  assert ask(previous, first, "model-1", "old") == old
  let assert Ok(turn) = process.receive(takeover, 0)
  let position = journal(context, turn, position, reply)
  case saved {
    Stopped -> {
      let assert Ok(sessions.StopAsked) =
        sessions.stop_turn(context.turns, session_id: session, turn_id: turn.id)
      let assert #(200, _) =
        support.call(context, turn, turn.token, "stopped", "stopped", [])
      Nil
    }
    First | Later | Neither | Extra -> {
      let position = journal(context, turn, position, marks)
      let position = journal(context, turn, position, results)
      assert ask(context, turn, "model-2", "finish") == done.output
      let _ = journal(context, turn, position, final)
      case saved == Extra {
        True -> {
          assert ask(context, turn, "model-3", "extra") == done.output
        }
        False -> Nil
      }
      let assert #(200, _) =
        support.call(context, turn, turn.token, "finish", "finish", [
          #("answer", json.string("{\"text\":\"done\"}")),
          #("private_draft", json.string("")),
        ])
      Nil
    }
  }
  let assert Ok(events) = audit.events(database, turn.id)
  let result = replay.saved(database, turn.id)
  assert audit.events(database, turn.id) == Ok(events)
  let base = turn.id <> "/model-1"
  let assert Ok([a, b]) = usage.attempts(database, turn.id, base)
  assert #(a.request_id, a.cost_micro) == #(base, Some(120))
  assert #(b.request_id, b.cost_micro) == #(base <> "/2", Some(120))
  result
}
