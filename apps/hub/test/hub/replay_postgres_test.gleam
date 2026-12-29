import audit
import gleam/bit_array
import gleam/bool
import gleam/crypto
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
import hub/replay/divergence
import hub/replay/run
import hub/replay_examples as examples
import hub/support
import models
import sessions
import usage

pub fn malformed_replay_input_is_not_silently_dropped_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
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

/// A prefix alone cannot turn a paid request into a tool's private answer.
pub fn replay_rejects_an_ask_agent_answer_without_a_receipt_test() -> Nil {
  use database <- support.with_database
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  let hub =
    support.hub(database, Some(provider))
    |> support.in_sandbox(support.fresh("sandbox"))
  let turn = support.claimed(hub, support.fresh("replay"))
  let assert #([history.Batch("v1:" <> meta, events), ..], _) =
    examples.fixture(examples.Success)
  let assert Ok(input) = json.parse(meta, answer.tree_decoder())
  let opening = list.map(events, fn(event) { history.Recorded(0, event) })
  let assert #(200, _) =
    support.call(hub, turn, turn.token, "events", "journal-0", [
      #("events", history_wire.journal(opening)),
      #("replay", input),
    ])
  let assert #(200, _) =
    support.call(
      hub,
      turn,
      turn.token,
      "model-calls",
      "model-1",
      support.model_body(support.model),
    )
  let assert Ok(Some(answer)) = hub.answers.find(turn.id <> "/model-1")
  let id = "consult/" <> bit_array.base16_encode(crypto.strong_random_bytes(32))
  let store = usage.postgres(database)
  let assert Ok(_) =
    usage.reserve(
      store,
      request_id: id,
      turn_id: turn.id,
      account: context.account,
      period: context.period,
      route: support.model,
      request_digest: "digest",
      price_version: "test-1",
      maximum_micro: 100,
      turn_limit_micro: 1_000_000,
      turn_request_limit: 100,
      shares: [],
    )
  let assert Ok(Nil) = usage.mark_sent(store, request_id: id)
  let assert Ok(Nil) = hub.answers.save(id, answer)
  let assert Error(divergence.Divergence(_, divergence.NoPaidAnswer)) =
    replay.saved(database, turn.id)
  Nil
}

pub fn paid_answers_and_production_journal_round_trip_test() -> Nil {
  round_trip(Answered)
}

/// The first send of every request has no answer, as after a killed hub or a
/// refusal of the provider; the next id of the series has it.
pub fn replay_skips_the_attempts_that_another_one_followed_test() -> Nil {
  round_trip(Refused)
}

/// A summary that a person asked for and that had no text left no receipt.
pub fn replay_passes_a_dropped_summary_test() -> Nil {
  let answer = fn(output, tokens) {
    models.Answer(support.model, output, tokens, 1, 0, 0)
  }
  let failed = fn(failure) { Error(models.Interrupted(failure)) }
  list.each(
    [
      Ok(answer("{\"content\":\"\",\"tool_calls\":[]}", 10)),
      // Without token counts, so its price is not known.
      Ok(answer("{\"content\":\"Blue\",\"tool_calls\":[]}", 0)),
      failed(models.Refused(400, models.NotAsked)),
      failed(models.ContextOverflow),
    ],
    fn(reply) { round_trip(NoSummary(reply)) },
  )
}

/// What the provider says to the first send of every request.
type FirstSend {
  Answered
  Refused
  /// It answers, but no summary comes of this reply.
  NoSummary(Result(models.Answer, models.Interrupted))
}

fn round_trip(first_send: FirstSend) -> Nil {
  use database <- support.with_database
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
          case first_send {
            NoSummary(reply) -> reply
            Answered | Refused ->
              Ok(models.Answer(
                support.model,
                "{\"content\":\"Blue\",\"reasoning\":\"\",\"tool_calls\":[]}",
                10,
                1,
                cached_input_tokens: 0,
                cache_write_tokens: 0,
              ))
          }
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
  let base = support.hub(database, Some(provider))
  support.drain(base)
  let #(input_tokens, asks) = case first_send {
    // There is room for the answer, only the person wants the summary.
    NoSummary(_) -> #(30_000, True)
    Answered | Refused -> #(3000, False)
  }
  let context =
    Context(..base, input_tokens:)
    |> support.in_sandbox(support.fresh("sandbox"))
  let session = support.fresh("replay")
  case example {
    examples.ToolError -> {
      seed_dialogue(context, session)
      use <- bool.guard(!asks, Nil)
      let path = "/api/v1/sessions/" <> session <> "/compact"
      let ask = support.post(path, support.access_token, "compact", [])
      let assert #(202, _) = support.send(context, ask)
      Nil
    }
    examples.Interrupted | examples.Success -> Nil
  }
  let turn = support.claimed(context, session)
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
    support.call(context, turn, turn.token, action, key, fields)
  }
  let _ =
    list.fold(batches, 0, fn(position, batch) {
      let assert "v1:" <> metadata = batch.replay
      let assert Ok(input) = json.parse(metadata, answer.tree_decoder())
      case support.text_of(metadata, "kind") {
        "completion" -> {
          case example, position {
            examples.ToolError, 2 -> {
              let #(status, _) =
                send("model-calls", "summary--1-100", [
                  #("model", json.string(support.model)),
                  #("tools_bytes", json.int(100)),
                ])
              case first_send {
                NoSummary(_) -> {
                  assert status == 409
                }
                Answered | Refused -> {
                  assert status == 200
                }
              }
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
        sessions.stop_turn(context.turns, session_id: session, turn_id: turn.id)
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
  let assert Ok(before) = audit.events(database, turn.id)
  let assert Ok(saved) = history.read_history(context.history, turn_id: turn.id)
  assert replay.saved(database, turn.id) == Ok(expected)
  assert replay.saved(database, turn.id) == Ok(expected)
  assert audit.events(database, turn.id) == Ok(before)
  assert history.read_history(context.history, turn_id: turn.id) == Ok(saved)
  assert support.count(sends) == list.length(replies)
}

fn seed_dialogue(context: context.Context, session: String) -> Nil {
  let question = session
  let request =
    support.post(
      "/api/v1/sessions/" <> session <> "/messages",
      support.access_token,
      "seed",
      [#("text", json.string(question))],
    )
  let assert #(202, _) = support.send(context, request)
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  let turn =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      claim_key,
    )
  let opening =
    history_wire.messages([history.System("rules"), history.User(question)])
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", "opening", [
      #("events", opening),
    ])
  let answer =
    json.object([#("text", json.string(string.repeat("blue ", 460)))])
    |> json.to_string
  let assert #(200, _) =
    support.call(context, turn, turn.token, "finish", "end", [
      #("answer", json.string(answer)),
      #("private_draft", json.string("")),
    ])
  Nil
}
