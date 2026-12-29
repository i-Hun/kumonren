//// The text of an answer in the event stream of its turn, from a provider that
//// writes slowly to a reader that hangs up, through the real Hub HTTP API.

import audit
import gleam/dict
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/live.{type Event, End, Event, Read, Say}
import hub/statement_counter
import hub/support.{type Turn}
import models
import sessions
import storage

const show_text = "show_text"

fn shown() -> List(#(String, json.Json)) {
  [#(show_text, json.bool(True))]
}

fn answer(text: String) -> List(#(String, json.Json)) {
  let text = json.object([#("text", json.string(text))]) |> json.to_string
  [#("answer", json.string(text)), #("private_draft", json.string(""))]
}

/// While the turn runs the reader hangs up after two seconds.
fn read(hub: String, turn: Turn, after: option.Option(Int)) -> live.Read {
  live.read(hub, turn.id, support.access_token, after, 2)
}

/// The shown parts: the request id of each and its text.
fn parts(events: List(Event)) -> List(#(String, String)) {
  list.filter_map(events, fn(event) {
    case event {
      Event(kind: "reply.text", request_id:, text: Some(Some(text)), ..) ->
        Ok(#(request_id, text))
      Event(..) -> Error(Nil)
    }
  })
}

/// As a client does it: the answer is the text of the last request id.
fn last_text(events: List(Event)) -> String {
  let parts = parts(events)
  let assert Ok(#(last, _)) = list.last(parts)
  list.key_filter(parts, last) |> string.concat
}

fn ids(events: List(Event)) -> List(Int) {
  list.map(events, fn(event) { event.id })
}

fn numbers(from: Int, to: Int) -> List(Int) {
  case from > to {
    True -> []
    False -> [from, ..numbers(from + 1, to)]
  }
}

fn stored(context: Context, turn: Turn) -> List(String) {
  let assert Ok(parts) =
    history.text_parts(context.history, turn_id: turn.id, from: 1, to: 1000)
  list.map(parts, fn(part) { part.text })
}

pub fn a_reader_follows_the_text_and_resumes_anywhere_test() -> Nil {
  let requests = process.new_subject()
  use database <- support.with_database
  let context = live.personal(database, live.provider(requests))
  let hub = live.serve(context)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let request_id = turn.id <> "/model-1"

  let answers = live.ask_model(hub, turn, shown())
  let steps = live.stream(requests)
  process.send(steps, Say("При"))
  // The provider has not finished, and the turn runs.
  let first = read(hub, turn, None)
  assert first.status == 200
  assert first.ended_by == live.Reader
  assert parts(first.events) == [#(request_id, "При")]
  assert support.states(context, session) == [sessions.Running]
  process.send(steps, Say("вет"))
  let assert Ok(cut) = list.last(first.events)
  let second = read(hub, turn, Some(cut.id))
  assert second.ended_by == live.Reader
  assert parts(second.events) == [#(request_id, "вет")]
  assert process.receive(answers, within: 0) == Error(Nil)

  process.send(steps, Say(" 😀\n"))
  process.send(steps, Say("конец"))
  process.send(steps, End)
  let assert Ok(#(200, body)) = process.receive(answers, within: 5000)
  let text = support.text_of(support.text_of(body, "output"), "content")
  assert text == "Привет 😀\nконец"
  // A repeat gets the saved answer and shows nothing again.
  let shown_once = stored(context, turn)
  let assert Ok(#(200, _)) =
    process.receive(live.ask_model(hub, turn, shown()), within: 5000)
  assert stored(context, turn) == shown_once
  let assert #(200, _) = live.engine(hub, turn, "finish", answer(text))

  let whole = read(hub, turn, None)
  assert whole.ended_by == live.Hub
  assert last_text(whole.events) == text
  let assert [sessions.Done(saved, _)] = support.states(context, session)
  assert saved
    == json.to_string(
      json.object([#("text", json.string(last_text(whole.events)))]),
    )
  let assert Ok(last) = list.last(whole.events)
  assert last.kind == "turn.done"
  assert ids(whole.events) == numbers(1, last.id)
  // Only a part of a text carries the field.
  assert list.all(whole.events, fn(event) {
    { event.kind == "reply.text" } == { event.text != None }
  })
  // What the reader got while the turn ran is the beginning of the same list.
  assert list.append(first.events, second.events)
    == list.take(
      whole.events,
      list.length(first.events) + list.length(second.events),
    )
  list.each(numbers(0, last.id - 1), fn(after) {
    let resumed = read(hub, turn, Some(after))
    assert ids(resumed.events) == numbers(after + 1, last.id)
    assert resumed.events == list.drop(whole.events, after)
  })
  assert read(hub, turn, Some(last.id)) == Read(204, [], live.Hub)
}

pub fn nothing_is_written_after_the_end_of_the_turn_test() -> Nil {
  use end <- list.each([
    fn(hub, _, turn) {
      let assert #(200, _) = live.engine(hub, turn, "finish", answer("early"))
      Nil
    },
    fn(hub, session, turn) {
      let assert #(200, _) = live.stop(hub, session, turn)
      Nil
    },
  ])
  let requests = process.new_subject()
  use database <- support.with_database
  let context = live.personal(database, live.provider(requests))
  let hub = live.serve(context)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let answers = live.ask_model(hub, turn, shown())
  let steps = live.stream(requests)
  process.send(steps, Say("before"))
  assert parts(read(hub, turn, None).events)
    == [#(turn.id <> "/model-1", "before")]

  end(hub, session, turn)
  let before = read(hub, turn, None)
  process.send(steps, Say(" after"))
  process.send(steps, End)
  // The answer is paid, so it is read to its end and saved.
  let assert Ok(#(200, _)) = process.receive(answers, within: 5000)
  assert stored(context, turn) == ["before"]
  // An engine that stops confirms it; that ends a stopped turn.
  let _ = live.engine(hub, turn, "stopped", [])
  let after = read(hub, turn, None)
  assert parts(after.events) == parts(before.events)
  let assert Ok(last) = list.last(after.events)
  assert list.contains(["turn.done", "turn.stopped"], last.kind)
  assert read(hub, turn, Some(last.id)) == Read(204, [], live.Hub)
}

pub fn an_engine_that_lost_the_turn_shows_nothing_test() -> Nil {
  let requests = process.new_subject()
  let received = process.new_subject()
  let provider = live.acknowledged_provider(requests, received)
  use database, heard <- statement_counter.with_database
  let context = live.personal(database, provider)
  let hub = live.serve(context)
  let session = support.fresh("s")
  // The claim has ample time left but is already eligible for a renewal to
  // the serving hub's longer lease. A renewal cannot silently be a no-op.
  let turn = support.claimed(Context(..context, claim_seconds: 600), session)
  let answers = live.ask_model(hub, turn, shown())
  let assert Ok(steps) = process.receive(requests, within: 5000)
  let send = fn(text) {
    process.send(steps, Say(text))
    process.receive(received, within: 5000)
  }
  let #(_, statements) =
    statement_counter.capture(heard, fn() {
      assert send("first") == Ok(Some(Ok(Nil)))
      assert send("second") == Ok(Some(Ok(Nil)))
    })
  assert !list.any(statements, fn(statement) {
    string.contains(statement, "update sessions.turn")
    && string.contains(statement, "lease_expires_at")
  })
  let durable = fn() {
    let assert Ok(events) = audit.events(database, turn.id)
    #(
      stored(context, turn),
      list.filter(events, fn(entry) { entry.event.kind == "reply.text" }),
    )
  }
  let before = durable()
  assert before.0 == ["first", "second"]
  let assert [_, _] = before.1

  // Release expires this turn's lease in PostgreSQL without clearing its fence.
  assert sessions.release_claim(database, turn.id, 1) == Ok(Nil)
  assert send("expired") == Ok(Some(Error(models.not_shown)))
  assert durable() == before

  let #(_, body) = support.claim_until(context, "Compare " <> session, 1000)
  assert support.text_of(body, "turn_id") == turn.id
  assert support.text_of(body, "token") != turn.token
  assert send("text") == Ok(None)
  process.send(steps, End)
  let assert Ok(#(200, body)) = process.receive(answers, within: 5000)
  assert support.text_of(body, "output") == "firstsecondexpiredtext"
  assert durable() == before
}

pub fn a_repeated_request_starts_a_new_text_test() -> Nil {
  let requests = process.new_subject()
  use database <- support.with_database
  let context = live.personal(database, live.provider(requests))
  let hub = live.serve(context)
  let turn = support.claimed(context, support.fresh("s"))
  let answers = live.ask_model(hub, turn, shown())
  live.refuse(requests, 503)
  let steps = live.stream(requests)
  process.send(steps, Say("second"))
  process.send(steps, End)
  let assert Ok(#(200, _)) = process.receive(answers, within: 5000)
  assert parts(read(hub, turn, None).events)
    == [#(turn.id <> "/model-1/2", "second")]
}

/// The first attempt had shown a text before it was refused.
pub fn the_texts_of_two_attempts_stay_apart_test() -> Nil {
  let provider =
    models.provider(fn(request) {
      let assert Some(show) = request.show
      case string.ends_with(request.request_id, "/2") {
        False -> {
          assert show("wrong") == Ok(Nil)
          Error(
            models.Interrupted(models.Refused(
              status: 503,
              wait: models.NotAsked,
            )),
          )
        }
        True -> {
          assert show("ri") == Ok(Nil)
          assert show("ght") == Ok(Nil)
          Ok(models.Answer(
            model: support.model,
            output: "{}",
            input_tokens: 1,
            output_tokens: 1,
            cached_input_tokens: 0,
            cache_write_tokens: 0,
          ))
        }
      }
    })
  use database <- support.with_database
  let context = live.personal(database, provider)
  let hub = live.serve(context)
  let turn = support.claimed(context, support.fresh("s"))
  let assert Ok(#(200, _)) =
    process.receive(live.ask_model(hub, turn, shown()), within: 5000)
  let events = read(hub, turn, None).events
  let first = turn.id <> "/model-1"
  assert parts(events)
    == [#(first, "wrong"), #(first <> "/2", "ri"), #(first <> "/2", "ght")]
  assert last_text(events) == "right"
}

/// The reply of the comparison holds a private draft and unchecked citations.
/// No engine may ask for it, and a summary is asked for without the field.
pub fn only_an_answer_of_the_personal_agent_is_shown_test() -> Nil {
  let sends = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.show == None)
      Ok(models.Answer(
        model: support.model,
        output: "{}",
        input_tokens: 1,
        output_tokens: 1,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  use database <- support.with_database
  let personal = live.personal(database, provider)
  let comparison = Context(..personal, reports: ["a", "b"])
  use #(context, body, hidden) <- list.each([
    #(comparison, shown(), True),
    #(personal, [#(show_text, json.bool(False))], True),
    #(personal, [], True),
    #(personal, shown(), False),
  ])
  let hub = live.serve(context)
  let turn = support.claimed(context, support.fresh("s"))
  let assert Ok(#(200, _)) =
    process.receive(live.ask_model(hub, turn, body), within: 5000)
  assert process.receive(sends, within: 0) == Ok(hidden)
  assert !list.any(read(hub, turn, None).events, fn(event) {
    event.kind == "reply.text"
  })
  let assert Ok(sessions.TurnFailed) =
    sessions.fail_turn(context.turns, turn.id, 1, "ended")
}

pub fn a_field_that_is_no_boolean_is_refused_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let context = live.personal(database, provider)
  let hub = live.serve(context)
  let turn = support.claimed(context, support.fresh("s"))
  let body = [#(show_text, json.string("yes"))]
  let assert Ok(#(422, _)) =
    process.receive(live.ask_model(hub, turn, body), within: 5000)
  assert support.count(sends) == 0
}

pub fn only_the_user_reads_the_text_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let context = live.personal(database, provider)
  let hub = live.serve(context)
  let turn = support.claimed(context, support.fresh("s"))
  use token <- list.each([support.engine_token, turn.token, "other", ""])
  assert live.read(hub, turn.id, token, None, 1) == Read(401, [], live.Hub)
}

/// The text is a temporary copy: the journal may name a part that is gone.
pub fn a_part_without_its_text_does_not_break_the_stream_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let context = live.personal(database, provider)
  let hub = live.serve(context)
  let turn = support.claimed(context, support.fresh("s"))
  let record = fn(transaction, part) {
    let facts = [
      #("request_id", audit.Code("r")),
      #("text_part", audit.Number(part)),
    ]
    audit.record(
      transaction,
      audit.Event(turn.id, "reply.text", dict.from_list(facts)),
    )
  }
  let assert Ok(Nil) =
    storage.transaction(
      context.database,
      on_failure: fn(failure) { failure },
      run: fn(transaction) {
        let assert Ok(Nil) = record(transaction, 7)
        let assert Ok(1) =
          history.add_text_part(transaction, turn_id: turn.id, text: "a")
        record(transaction, 1)
      },
    )
  let assert #(200, _) = live.engine(hub, turn, "finish", answer("a"))
  let events = read(hub, turn, None).events
  let texts =
    list.filter(events, fn(event) { event.kind == "reply.text" })
    |> list.map(fn(event) { event.text })
  assert texts == [Some(None), Some(Some("a"))]
  let assert Ok(Event(kind: "turn.done", ..)) = list.last(events)
  Nil
}
