import audit
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/answer
import hub/context.{Context, Sandbox}
import hub/history_wire
import hub/replay
import hub/replay/run
import hub/replay_examples as examples
import hub/support
import models
import sessions

pub fn malformed_replay_input_is_not_silently_dropped_test() {
  let context = support.hub(support.database(), None)
  let turn = support.claimed(context, support.fresh("replay"))
  let fields = [
    #(
      "events",
      json.preprocessed_array([
        json.object([
          #("kind", json.string("user")),
          #("text", json.string("task")),
        ]),
      ]),
    ),
    #("replay", json.object([#("kind", json.string("future"))])),
  ]
  assert support.call(context, turn, turn.token, "events", "journal-0", fields)
    == #(422, "{\"error\":\"invalid_body\"}")
}

pub fn paid_answers_and_production_journal_round_trip_test() {
  let db = support.database()
  use example <- list.each([
    examples.ToolError,
    examples.Interrupted,
    examples.Success,
  ])
  let #(batches, replies) = examples.fixture(example)
  let sends = process.new_subject()
  let provider =
    models.provider(fn(request) {
      let assert Ok(reply) =
        list.find(replies, fn(reply) {
          string.ends_with(request.request_id, string.drop_start(reply.key, 4))
        })
      process.send(sends, request.request_id)
      Ok(models.Answer(reply.model, reply.output, 10, 1))
    })
  let ctx =
    Context(
      ..support.hub(db, Some(provider)),
      sandbox: Some(Sandbox("http://unused.invalid", "local", "unused")),
    )
  let session = support.fresh("replay")
  let turn = support.claimed(ctx, session)
  let send = fn(action, key, fields) {
    support.call(ctx, turn, turn.token, action, key, fields)
  }
  let _ =
    list.fold(batches, 0, fn(position, batch) {
      let assert "v1:" <> metadata = batch.replay
      let assert Ok(input) = json.parse(metadata, answer.tree_decoder())
      case support.text_of(metadata, "kind") {
        "completion" -> {
          let key = case position {
            2 -> "model-1"
            _ -> "model-2"
          }
          let assert #(200, _) =
            send("model-calls", key, support.model_body(support.model))
          Nil
        }
        _ -> Nil
      }
      let events =
        list.map(batch.events, fn(event) { history.Recorded(0, event) })
      let assert #(200, _) =
        send("events", "journal-" <> int.to_string(position), [
          #("events", history_wire.journal(events)),
          #("replay", input),
        ])
      position + list.length(events)
    })
  let expected = case example {
    examples.Interrupted | examples.Success -> {
      let assert Ok(sessions.StopAsked) =
        sessions.stop_turn(ctx.turns, session_id: session, turn_id: turn.id)
      let assert #(200, _) = send("stopped", "stopped", [])
      case example == examples.Success {
        True -> run.Interrupted(8)
        False -> run.Interrupted(5)
      }
    }
    examples.ToolError -> {
      let assert #(200, _) =
        send("finish", "finish", [
          #("answer", json.string("{\"text\":\"done\"}")),
          #("private_draft", json.string("")),
        ])
      run.Finished
    }
  }
  let assert Ok(before) = audit.events(db, turn.id)
  let assert Ok(saved) = history.read_history(ctx.history, turn_id: turn.id)
  assert replay.saved(db, turn.id) == Ok(expected)
  assert replay.saved(db, turn.id) == Ok(expected)
  assert audit.events(db, turn.id) == Ok(before)
  assert history.read_history(ctx.history, turn_id: turn.id) == Ok(saved)
  assert support.count(sends) == list.length(replies)
}
