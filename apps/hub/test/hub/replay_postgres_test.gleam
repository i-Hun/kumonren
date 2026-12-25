import audit
import gleam/bool
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/answer
import hub/context.{Context}
import hub/history_wire
import hub/replay
import hub/replay/run
import hub/replay_examples as examples
import hub/support
import models
import sessions

pub fn malformed_replay_input_is_not_silently_dropped_test() -> Nil {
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

pub fn paid_answers_and_production_journal_round_trip_test() -> Nil {
  round_trip(Answered)
}

/// The first send of every request has no answer, as after a killed hub or a
/// refusal of the provider; the next id of the series has it.
pub fn replay_skips_the_attempts_that_another_one_followed_test() -> Nil {
  round_trip(Refused)
}

/// What the provider says to the first send of every request.
type FirstSend {
  Answered
  Refused
}

fn round_trip(first_send: FirstSend) -> Nil {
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
      let first = !string.ends_with(request.request_id, "/2")
      let id = case first {
        True -> request.request_id
        False -> string.drop_end(request.request_id, 2)
      }
      use <- bool.guard(
        first_send == Refused && first,
        Error(models.Interrupted(failure: models.Refused(429, models.NotAsked))),
      )
      case string.ends_with(id, "/summary--1-100") {
        True ->
          Ok(models.Answer(
            support.model,
            "{\"content\":\"Blue\",\"reasoning\":\"\",\"tool_calls\":[]}",
            10,
            1,
            cached_input_tokens: 0,
            cache_write_tokens: 0,
          ))
        False -> {
          let assert Ok(reply) =
            list.find(replies, fn(reply) {
              string.ends_with(id, string.drop_start(reply.key, 4))
            })
          process.send(sends, request.request_id)
          Ok(models.Answer(
            reply.model,
            reply.output,
            10,
            1,
            cached_input_tokens: 0,
            cache_write_tokens: 0,
          ))
        }
      }
    })
  let base = support.hub(db, Some(provider))
  support.drain(base)
  let ctx =
    Context(..base, input_tokens: 3000)
    |> support.in_sandbox(support.fresh("sandbox"))
  let session = support.fresh("replay")
  case example {
    examples.ToolError -> seed_dialogue(ctx, session)
    examples.Interrupted | examples.Success -> Nil
  }
  let turn = support.claimed(ctx, session)
  let batches = case example {
    examples.ToolError -> {
      let assert [history.Batch(meta, [system, _]), ..rest] = batches
      let question = string.repeat("why ", 180) <> session
      let asked = history.Said(history.User(question))
      [history.Batch(meta, [system, asked]), ..rest]
    }
    examples.Interrupted | examples.Success -> batches
  }
  let send = fn(action, key, fields) {
    support.call(ctx, turn, turn.token, action, key, fields)
  }
  let _ =
    list.fold(batches, 0, fn(position, batch) {
      let assert "v1:" <> metadata = batch.replay
      let assert Ok(input) = json.parse(metadata, answer.tree_decoder())
      case support.text_of(metadata, "kind") {
        "completion" -> {
          case example, position {
            examples.ToolError, 2 -> {
              let assert #(200, _) =
                send("model-calls", "summary--1-100", [
                  #("model", json.string(support.model)),
                  #("tools_bytes", json.int(100)),
                ])
              Nil
            }
            examples.ToolError, _
            | examples.Interrupted, _
            | examples.Success, _
            -> Nil
          }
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

fn seed_dialogue(ctx: context.Context, session: String) -> Nil {
  let question = session
  let request =
    support.post(
      "/api/v1/sessions/" <> session <> "/messages",
      support.access_token,
      "seed",
      [#("text", json.string(question))],
    )
  let assert #(202, _) = support.send(ctx, request)
  let #(claim_key, body) = support.claim_until(ctx, question, 1000)
  let turn =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      claim_key,
    )
  let opening =
    history_wire.messages([history.System("rules"), history.User(question)])
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "events", "opening", [
      #("events", opening),
    ])
  let answer =
    json.object([#("text", json.string(string.repeat("blue ", 460)))])
    |> json.to_string
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "finish", "end", [
      #("answer", json.string(answer)),
      #("private_draft", json.string("")),
    ])
  Nil
}
