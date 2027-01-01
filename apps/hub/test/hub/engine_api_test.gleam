import audit
import gleam/bit_array
import gleam/dict
import gleam/erlang/process
import gleam/http/request
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import hub/action_log_support
import hub/config
import hub/context.{type Context, Context}
import hub/reports
import hub/sql
import hub/support.{type Turn}
import identity
import models
import pog
import sessions
import storage
import wisp/internal

const no_work = #(409, "{\"error\":\"turn_finished\"}")

fn events(database: pog.Connection, turn: Turn, kind: String) -> Int {
  let assert Ok(events) = audit.events(database, turn.id)
  list.count(events, fn(event) { event.event.kind == kind })
}

pub fn claim_gives_the_turn_once_and_repeats_with_the_same_key_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None) |> support.comparing
  let session = support.fresh("s")
  let #(claim_key, first) = support.open_and_claim(context, session)
  assert support.text_of(first, "question") == "Compare " <> session
  assert support.text_of(first, "model") == support.model
  assert string.contains(first, "\"tools\":[\"atlas.read\",\"ask\"]")
  assert string.contains(first, "\"reports\":[\"a\",\"b\"]")

  let assert #(200, second) = support.claim(context, claim_key)
  assert support.text_of(second, "turn_id") == support.text_of(first, "turn_id")

  // Every other waiting turn was taken before this one.
  assert support.claim(context, support.fresh("claim")) == #(204, "")
}

pub fn a_repeated_message_opens_no_second_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let session = support.fresh("s")
  let assert #(202, _) = support.message(context, session, "Hello")
  let assert #(202, _) = support.message(context, session, "Hello")
  assert support.states(context, session) == [sessions.Running]
}

pub fn a_turn_from_claim_to_answer_has_each_effect_once_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let context =
    support.hub(
      database,
      Some(support.provider(sends, support.model, fn() { Nil })),
    )
    |> support.comparing
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let #(name, source) = support.document(context)

  let model = fn(key) {
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      key,
      support.model_body(support.model),
    )
  }
  let assert #(200, answered) = model("m-1")
  assert support.text_of(answered, "output") == "synthetic output"
  assert model("m-1") == #(200, answered)
  assert support.count(sends) == 1

  let tool = fn() {
    support.call(
      context,
      turn,
      turn.token,
      "tool-calls",
      "t-1",
      support.tool_body("atlas.read", name),
    )
  }
  let assert #(200, read) = tool()
  assert tool() == #(200, read)
  assert events(database, turn, "tool.read") == 1

  let body = support.finish_body(name, support.first_sessions(source))
  let finish = fn() {
    support.call(context, turn, turn.token, "finish", "f-1", body)
  }
  assert finish() == #(200, "{\"state\":\"done\",\"replayed\":false}")
  let assert #(200, session_body) = support.read(context, session)
  assert finish() == #(200, "{\"state\":\"done\",\"replayed\":true}")
  assert support.read(context, session) == #(200, session_body)

  assert string.contains(session_body, "\"state\":\"done\"")
  assert string.contains(session_body, "/rows/0/sessions")
  assert string.contains(session_body, "\"private_draft\":\"private note\"")
  // 100 input tokens at 1 and 10 output tokens at 2 microdollars.
  assert string.contains(
    session_body,
    "\"cost\":{\"settled_micro\":120,\"held_micro\":0}",
  )

  // The turn is finished: nothing more is accepted for it.
  assert model("m-2") == no_work
  assert tool() == no_work
  assert support.call(context, turn, turn.token, "renew", "r-1", []) == no_work
  assert support.count(sends) == 0
  assert support.call(
      context,
      turn,
      turn.token,
      "finish",
      "f-2",
      support.finish_body(name, 0),
    ).0
    != 200
  assert support.call(context, turn, turn.token, "fail", "x-1", [
      #("code", json.string("late")),
    ])
    == no_work
  assert support.claim(context, turn.claim_key) == no_work
}

pub fn the_token_of_another_turn_is_refused_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let context =
    support.hub(
      database,
      Some(support.provider(sends, support.model, fn() { Nil })),
    )
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let other = support.claimed(context, support.fresh("s"))
  let #(name, source) = support.document(context)

  use #(action, body) <- list.each([
    #("model-calls", support.model_body(support.model)),
    #("tool-calls", support.tool_body("atlas.read", name)),
    #("renew", []),
    #("release", []),
    #("finish", support.finish_body(name, support.first_sessions(source))),
    #("fail", [#("code", json.string("stolen"))]),
    #("stopped", []),
  ])
  assert support.call(context, turn, other.token, action, "k", body)
    == #(403, "{\"error\":\"other_turn\"}")
  // Neither key of the hub opens a turn.
  assert support.call(context, turn, support.engine_token, action, "k", body).0
    == 401
  assert support.call(context, turn, support.access_token, action, "k", body).0
    == 401
  assert support.count(sends) == 0
  assert support.states(context, session) == [sessions.Running]
}

/// A good token on another turn has an engine behind it, so a stranger who was
/// refused before does not hide it.
pub fn each_token_of_another_turn_is_in_the_log_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("s"))
  let other = support.claimed(context, support.fresh("s"))
  let start = action_log_support.mark(database)
  list.each(["forged", other.token, other.token, "forged"], fn(token) {
    support.call(context, turn, token, "renew", "k", [])
  })
  let entries =
    action_log_support.after(database, start)
    |> action_log_support.targeting("engine/turn")
  assert action_log_support.who(entries)
    == list.repeat(#("token.refused", audit.Anonymous, None, audit.Denied), 3)
}

pub fn only_the_engine_claims_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let request =
    support.post(
      "/internal/v1/turns/claim",
      support.access_token,
      "claim-user",
      [],
    )
  assert support.send(context, request).0 == 401
}

pub fn another_model_and_another_tool_are_refused_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let context =
    support.hub(
      database,
      Some(support.provider(sends, support.model, fn() { Nil })),
    )
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let #(name, _) = support.document(context)

  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m",
      support.model_body("other"),
    )
    == #(403, "{\"error\":\"model_not_allowed\"}")
  assert support.call(
      context,
      turn,
      turn.token,
      "tool-calls",
      "t",
      support.tool_body("atlas.write", name),
    )
    == #(403, "{\"error\":\"tool_denied\"}")
  assert support.count(sends) == 0
  assert events(database, turn, "tool.read") == 0
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, "\"settled_micro\":0,\"held_micro\":0")
  let assert [refused] =
    action_log_support.after(database, 0)
    |> action_log_support.targeting("turn/" <> turn.id)
    |> action_log_support.named("model.request")
  assert refused.action.outcome == audit.Denied
  assert refused.action.facts
    == dict.from_list([
      #("turn_id", audit.Code(turn.id)),
      #("reason", audit.Code("model_not_allowed")),
    ])

  // The hub was restarted with another model while the turn kept its token.
  let assert Ok(route) = models.route("other", "v1", 1, 1, 100)
  let restarted = Context(..context, route:)
  let body = support.model_body(support.model)
  assert support.call(restarted, turn, turn.token, "model-calls", "n", body).0
    == 403
  assert support.count(sends) == 0
  let assert [_, second] =
    action_log_support.after(database, 0)
    |> action_log_support.targeting("turn/" <> turn.id)
    |> action_log_support.named("model.request")
  assert second.action.outcome == audit.Denied
}

pub fn a_saved_answer_that_cannot_be_saved_still_answers_and_charges_once_test() -> Nil {
  use database <- support.with_database
  let seed_sends = process.new_subject()
  let seed_context =
    support.hub(
      database,
      Some(support.provider(seed_sends, support.model, fn() { Nil })),
    )
  let seed_turn = support.claimed(seed_context, support.fresh("s"))
  let assert #(200, _) =
    support.call(
      seed_context,
      seed_turn,
      seed_turn.token,
      "model-calls",
      "seed",
      support.model_body(support.model),
    )
  let seed_id = seed_turn.id <> "/seed"

  let sends = process.new_subject()
  let answers = models.postgres(database)
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      let assert Ok(Some(saved)) = answers.find(seed_id)
      // Another row for this request wins the race before the step saves.
      let assert Ok(Nil) = answers.save(request.request_id, saved)
      Ok(models.Answer(
        model: support.model,
        output: "synthetic output",
        input_tokens: 100,
        output_tokens: 10,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  let context = support.hub(database, Some(provider))
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let model = fn() {
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m-1",
      support.model_body(support.model),
    )
  }
  let assert #(200, answered) = model()
  assert support.text_of(answered, "output") == "synthetic output"
  assert support.count(sends) == 1
  // The answer is still returned and settled, and a replay sends nothing.
  let assert #(200, replayed) = model()
  assert replayed == answered
  assert support.count(sends) == 0
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, "\"settled_micro\":120,\"held_micro\":0")
}

pub fn an_answer_of_another_model_fails_the_turn_test() -> Nil {
  let sends = process.new_subject()
  use database <- support.with_database
  let context =
    support.hub(
      database,
      Some(support.provider(sends, "swapped-model", fn() { Nil })),
    )
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m",
      support.model_body(support.model),
    )
    == #(502, "{\"error\":\"model_mismatch\"}")
  assert support.states(context, session) == [sessions.Failed("model_mismatch")]
}

pub fn without_a_provider_nothing_is_reserved_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m",
      support.model_body(support.model),
    )
    == #(503, "{\"error\":\"provider_not_configured\"}")
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, "\"settled_micro\":0,\"held_micro\":0")
}

/// No complete answer came, so the price is not known: the maximum of each of
/// the three sends is counted.
pub fn an_interrupted_call_is_shown_at_its_maximum_test() -> Nil {
  let interrupted =
    models.provider(fn(_) {
      Error(models.Interrupted(failure: models.Lost("timeout")))
    })
  use database <- support.with_database
  let context = support.hub(database, Some(interrupted))
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m",
      support.model_body(support.model),
    )
    == #(502, "{\"error\":\"outcome_unknown\"}")
  // Two input bytes and 1024 spare tokens at 1, 1000 output tokens at 2.
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, "\"settled_micro\":0,\"held_micro\":9117")
}

/// The person is asked to choose another model only with proof that another
/// send would not help. `sends` counts what the provider got.
pub fn only_a_proven_failure_says_the_model_is_unavailable_test() -> Nil {
  let unknown = #(502, "{\"error\":\"outcome_unknown\"}")
  // The provider may answer later: the turn sleeps.
  let asleep = #(409, "{\"error\":\"models_cooling\"}")
  let unavailable = #(409, "{\"error\":\"model_unavailable\"}")
  use #(failure, expected, sends) <- list.each([
    #(models.Lost("connection"), asleep, 3),
    #(models.Refused(504, models.NotAsked), asleep, 3),
    // A page of a proxy instead of the answer of the provider.
    #(models.Unproven(503, models.NotAsked), asleep, 3),
    #(models.Lost("invalid_reply"), unknown, 1),
    #(models.Lost("partial_reply"), unknown, 1),
    #(models.Lost("reply_too_large"), unknown, 1),
    #(models.Unproven(404, models.NotAsked), unavailable, 1),
    #(models.Refused(401, models.NotAsked), unavailable, 1),
    #(models.Refused(404, models.NotAsked), unavailable, 1),
    #(models.Unusable("tls"), unavailable, 1),
  ])
  use database <- support.with_database
  let sent = process.new_subject()
  let provider =
    models.provider(fn(_) {
      process.send(sent, "send")
      Error(models.Interrupted(failure:))
    })
  let context = support.hub(database, Some(provider))
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m",
      support.model_body(support.model),
    )
    == expected
  assert support.count(sent) == sends
  // The proof of a refusal also gives the money back. Without one the price is
  // not known and the maximum stays counted.
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, "\"held_micro\":0")
    == { expected == unavailable }
}

/// A temporary refusal is sent once more under the next request id. The first
/// attempt costs nothing and the second is charged at its price.
pub fn a_temporary_refusal_is_sent_once_more_test() -> Nil {
  let first = process.new_subject()
  process.send(first, Nil)
  let sends = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      case process.receive(first, within: 0) {
        Ok(_) ->
          Error(
            models.Interrupted(failure: models.Refused(
              status: 503,
              wait: models.NotAsked,
            )),
          )
        Error(Nil) ->
          Ok(models.Answer(
            model: support.model,
            output: "synthetic output",
            input_tokens: 100,
            output_tokens: 10,
            cached_input_tokens: 0,
            cache_write_tokens: 0,
          ))
      }
    })
  use database <- support.with_database
  let context = support.hub(database, Some(provider))
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m",
      support.model_body(support.model),
    )
    == #(200, "{\"output\":\"synthetic output\",\"charged_micro\":120}")
  assert support.count(sends) == 2
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, "\"settled_micro\":120,\"held_micro\":0")
}

pub fn a_false_citation_leaves_the_turn_running_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None) |> support.comparing
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let #(name, source) = support.document(context)
  let assert #(200, _) =
    support.call(
      context,
      turn,
      turn.token,
      "tool-calls",
      "t",
      support.tool_body("atlas.read", name),
    )
  let body = support.finish_body(name, support.first_sessions(source) + 1)
  assert support.call(context, turn, turn.token, "finish", "f", body)
    == #(422, "{\"error\":\"invalid_citation\"}")
  assert support.states(context, session) == [sessions.Running]
}

/// Another reader may take the second of two equal keys, so only the checked
/// one is stored.
pub fn a_second_key_cannot_hide_an_unchecked_citation_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None) |> support.comparing
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let hidden =
    "[{\"citations\":[{\"report\":\"invented\",\"pointer\":\"/x\",\"value\":7}]}]"
  let body = [
    #("answer", json.string("{\"deltas\":[],\"deltas\":" <> hidden <> "}")),
    #("private_draft", json.string("note")),
  ]
  let finish = fn() {
    support.call(context, turn, turn.token, "finish", "f", body)
  }
  assert finish() == #(200, "{\"state\":\"done\",\"replayed\":false}")
  let #(_, stored) = support.read(context, session)
  assert !string.contains(stored, "invented")
  // A repeat of an accepted answer is still the same answer.
  assert finish() == #(200, "{\"state\":\"done\",\"replayed\":true}")
}

pub fn a_repeated_failure_is_stored_once_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let fail = fn() {
    support.call(context, turn, turn.token, "fail", "x", [
      #("code", json.string("engine_stopped")),
    ])
  }
  assert fail() == #(200, "{\"state\":\"failed\",\"replayed\":false}")
  assert fail() == #(200, "{\"state\":\"failed\",\"replayed\":true}")
  assert support.states(context, session) == [sessions.Failed("engine_stopped")]
}

pub fn every_engine_request_needs_an_idempotency_key_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("s"))
  assert support.claim(context, "").0 == 422
  use action <- list.each([
    "model-calls", "tool-calls", "renew", "release", "finish", "fail", "stopped",
  ])
  assert support.call(context, turn, turn.token, action, "", [])
    == #(422, "{\"error\":\"invalid_idempotency_key\"}")
}

/// `during` runs when the hub reads the body: the headers are already checked.
fn send_slowly(
  context: Context,
  turn: Turn,
  action: String,
  body: List(#(String, json.Json)),
  during: fn() -> Nil,
) -> #(Int, String) {
  let text = json.object(body) |> json.to_string
  let reader = fn(_) {
    during()
    Ok(
      internal.Chunk(bit_array.from_string(text), fn(_) {
        Ok(internal.ReadingFinished)
      }),
    )
  }
  let path = "/internal/v1/turns/" <> turn.id <> "/" <> action
  support.post(path, turn.token, action, body)
  |> request.set_body(internal.make_connection(reader, "secret-key-base"))
  |> support.send(context, _)
}

pub fn a_turn_that_ends_while_the_body_arrives_gets_nothing_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let context =
    support.hub(
      database,
      Some(support.provider(sends, support.model, fn() { Nil })),
    )
  let #(name, _) = support.document(context)

  use #(action, body) <- list.each([
    #("model-calls", support.model_body(support.model)),
    #("tool-calls", support.tool_body("atlas.read", name)),
    #("release", []),
  ])
  let turn = support.claimed(context, support.fresh("s"))
  let fail = fn() {
    let assert #(200, _) =
      support.call(context, turn, turn.token, "fail", "x", [
        #("code", json.string("engine_stopped")),
      ])
    Nil
  }
  assert send_slowly(context, turn, action, body, fail) == no_work
  assert support.count(sends) == 0
  assert events(database, turn, "tool.read") == 0
}

pub fn a_token_that_expires_while_the_body_arrives_is_refused_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let context =
    support.hub(
      database,
      Some(support.provider(sends, support.model, fn() { Nil })),
    )
  let turn = support.claimed(context, support.fresh("s"))
  let expired = process.new_subject()
  let clock =
    identity.clock(now: fn() {
      case process.receive(expired, within: 0) {
        Ok(Nil) -> 9_999_999_999
        Error(Nil) -> {
          let #(seconds, _) =
            timestamp.system_time()
            |> timestamp.to_unix_seconds_and_nanoseconds
          seconds
        }
      }
    })
  use #(action, body) <- list.each([
    #("model-calls", support.model_body(support.model)),
    #("release", []),
  ])
  let answer =
    send_slowly(Context(..context, clock:), turn, action, body, fn() {
      process.send(expired, Nil)
    })
  assert answer == #(401, "{\"error\":\"unauthorized\"}")
  assert support.count(sends) == 0
}

fn open_transactions(database: pog.Connection) -> Int {
  let assert Ok(returned) = sql.count_open_transactions(database)
  let assert [row] = returned.rows
  row.open
}

pub fn no_transaction_is_open_while_the_provider_is_called_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let seen = process.new_subject()
  let during = fn() { process.send(seen, open_transactions(database)) }
  let context =
    support.hub(database, Some(support.provider(sends, support.model, during)))
  let turn = support.claimed(context, support.fresh("s"))
  let assert #(200, _) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m",
      support.model_body(support.model),
    )
  assert process.receive(seen, within: 0) == Ok(0)

  // The probe does see a transaction that is open on another connection.
  use observer <- support.with_database
  assert storage.transaction(
      database,
      on_failure: fn(failure) { failure },
      run: fn(transaction) {
        let assert Ok(_) = sql.count_open_transactions(transaction)
        Ok(open_transactions(observer))
      },
    )
    == Ok(1)
}

pub fn configured_reports_are_stored_and_named_to_the_engine_test() -> Nil {
  use database <- support.with_database
  let files = [
    "../../deploy/compose/reports/smoke-a.json",
    "../../deploy/compose/reports/smoke-b.json",
  ]
  let settings =
    dict.from_list([
      #("KUMONREN_REPORT_A", "/reports/smoke-a.json"),
      #("KUMONREN_REPORT_B", "/reports/smoke-b.json"),
      ..support.settings()
    ])
  let assert Ok(config) = config.read(support.reader(settings))
  // The claim made here is left open: it must not come back to a later test.
  let context =
    Context(..context.build(database, config, None), claim_seconds: 900)
  // A restart of the hub loads the same files again.
  assert reports.load(context.documents, files) == Ok(Nil)
  assert reports.load(context.documents, files) == Ok(Nil)
  let #(_, body) = support.open_and_claim(context, support.fresh("s"))
  assert string.contains(body, "\"reports\":[\"smoke-a\",\"smoke-b\"]")
}

pub fn one_report_alone_is_refused_test() -> Nil {
  let settings =
    dict.from_list([
      #("KUMONREN_REPORT_A", "/reports/smoke-a.json"),
      ..support.settings()
    ])
  assert config.read(support.reader(settings))
    == Error(config.Missing("KUMONREN_REPORT_B"))
}
