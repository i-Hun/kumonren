//// The HTTP decisions around the turn event stream.

import audit
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/time/timestamp
import hub/turn_events
import hub/turn_events/stream

fn recorded(sequence: Int) -> audit.Recorded {
  audit.Recorded(
    sequence:,
    event: audit.Event(
      turn_id: "t-1",
      kind: "usage.reserved",
      facts: dict.from_list([
        #("request_id", audit.Code("r-1")),
        #("maximum_micro", audit.Number(100)),
      ]),
    ),
    created_at: timestamp.from_unix_seconds(1_700_000_000),
  )
}

pub fn last_event_id_means_a_position_test() -> Nil {
  assert turn_events.cursor(None) == turn_events.Start
  assert turn_events.cursor(Some("0")) == turn_events.From(0)
  assert turn_events.cursor(Some("7")) == turn_events.From(7)
  assert turn_events.cursor(Some("-1")) == turn_events.Invalid
  assert turn_events.cursor(Some("abc")) == turn_events.Invalid
  assert turn_events.cursor(Some("")) == turn_events.Invalid
}

pub fn only_our_bearer_token_is_accepted_test() -> Nil {
  assert turn_events.bearer_matches(Some("Bearer secret"), "secret")
  assert !turn_events.bearer_matches(Some("Bearer other"), "secret")
  assert !turn_events.bearer_matches(Some("secret"), "secret")
  assert !turn_events.bearer_matches(None, "secret")
}

pub fn an_ended_turn_with_nothing_new_has_no_stream_test() -> Nil {
  assert turn_events.plan(Ok(audit.Page(events: [], next: audit.Ended)))
    == turn_events.NoContent
  assert turn_events.plan(
      Ok(audit.Page(events: [recorded(2)], next: audit.Ended)),
    )
    == turn_events.Stream
  assert turn_events.plan(Ok(audit.Page(events: [], next: audit.Wait(0))))
    == turn_events.Stream
  assert turn_events.plan(
      Ok(audit.Page(events: [recorded(1)], next: audit.ReadOn(1))),
    )
    == turn_events.Stream
}

pub fn each_refusal_has_its_status_and_code_test() -> Nil {
  assert turn_events.plan(Error(audit.UnknownTurn))
    == turn_events.Fail(404, "unknown_turn")
  assert turn_events.plan(Error(audit.UnknownSequence))
    == turn_events.Fail(409, "unknown_sequence")
  assert turn_events.plan(Error(audit.TryAgain))
    == turn_events.Fail(503, "try_again")
  assert turn_events.plan(Error(audit.Failed(detail: "broken")))
    == turn_events.Fail(500, "internal")
}

fn read(
  source: String,
  path: List(String),
  decoder: decode.Decoder(a),
) -> Result(a, json.DecodeError) {
  json.parse(source, decode.at(path, decoder))
}

pub fn an_event_carries_its_number_kind_facts_and_time_test() -> Nil {
  let source = stream.payload(recorded(5), dict.from_list([#(5, "text")]))
  let assert Ok(5) = read(source, ["sequence"], decode.int)
  let assert Ok("t-1") = read(source, ["turn_id"], decode.string)
  let assert Ok("usage.reserved") = read(source, ["kind"], decode.string)
  let assert Ok("r-1") = read(source, ["facts", "request_id"], decode.string)
  let assert Ok(100) = read(source, ["facts", "maximum_micro"], decode.int)
  let assert Ok("2023-11-14T22:13:20Z") =
    read(source, ["created_at"], decode.string)
  let assert Error(_) = read(source, ["text"], decode.dynamic)
  Nil
}

pub fn a_part_of_a_reply_carries_its_text_test() -> Nil {
  let part = fn(facts) {
    let event = audit.Event("t-1", "reply.text", dict.from_list(facts))
    let source =
      stream.payload(
        audit.Recorded(..recorded(5), event:),
        dict.from_list([#(2, "при\n")]),
      )
    read(source, ["text"], decode.optional(decode.string))
  }
  assert part([#("text_part", audit.Number(2))]) == Ok(Some("при\n"))
  assert part([#("text_part", audit.Number(3))]) == Ok(None)
  assert part([]) == Ok(None)
}
