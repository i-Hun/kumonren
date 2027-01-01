import cli/command
import cli/conversation
import cli/events
import cli/sign_in
import cli/view
import gleam/json
import gleam/option.{None, Some}
import gleam/string

pub fn a_terminal_gets_no_control_characters_test() -> Nil {
  assert view.clean("a\u{001b}[2Kb\r\u{202e}c\n\tdé")
    == "a\\u{1B}[2Kb\\u{D}\\u{202E}c\n\tdé"
  let card =
    conversation.Card(
      "a1",
      "send",
      "{\"to\":\"x\u{001b}[1A\"}",
      "d1",
      "t",
      True,
      [],
    )
  let shown = view.card(card, command.Place(Some("ops"), "orders"))
  assert !string.contains(shown, "\u{001b}")
  assert string.contains(shown, "kumonren approve orders --team ops a1 d1")
  // Before the arguments, which may fill the screen.
  let assert Ok(#(before, _)) = string.split_once(shown, "Arguments: ")
  assert string.contains(before, "may have been done")
}

/// A person reads the text of an answer, not the object around it.
pub fn the_text_of_an_answer_is_read_out_test() -> Nil {
  let answer = fn(raw) {
    let body =
      json.object([
        #(
          "messages",
          json.preprocessed_array([
            json.object([
              #("sequence", json.int(1)),
              #("text", json.string("Hi")),
              #("cancelled", json.bool(False)),
              #("correction_read", json.null()),
              #(
                "turn",
                json.object([
                  #("turn_id", json.string("u1")),
                  #("state", json.string("done")),
                  #("answer", json.string(raw)),
                ]),
              ),
            ]),
          ]),
        ),
      ])
    let assert Ok([conversation.Message(turn: Some(turn), ..)]) =
      json.parse(json.to_string(body), conversation.decoder())
    turn.state
  }
  assert answer("{\"text\":\"Hello\\nthere\"}")
    == conversation.Done("Hello\nthere")
  let rows = "{\"deltas\":[],\"text\":\"x\"}"
  assert answer(rows) == conversation.Done(rows)
  assert answer("Hello") == conversation.Done("Hello")
}

pub fn a_taken_back_message_is_not_shown_test() -> Nil {
  let body =
    "{\"messages\":[{\"sequence\":1,\"text\":\"Hi\",\"undone\":true,"
    <> "\"cancelled\":false,\"correction_read\":null,\"turn\":null}]}"
  assert json.parse(body, conversation.decoder()) == Ok([])
}

pub fn money_is_told_in_dollars_test() -> Nil {
  assert view.money(1_000_220) == "$1.000220"
  assert view.money(0) == "$0.000000"
}

pub fn events_are_cut_at_their_ends_test() -> Nil {
  let first =
    "id: 1\nretry: 1000\ndata: {\"sequence\":1,\"turn_id\":\"u\",\"kind\":\"reply.text\",\"facts\":{\"request_id\":\"r\",\"text_part\":1},\"created_at\":\"t\",\"text\":\"Hé\"}\n\n"
  let bytes = <<first:utf8, "data: {\"sequence\":2,\"kind\":":utf8>>
  let assert #([event], rest) = events.split(bytes)
  assert event.sequence == 1
  assert event.request == Some("r")
  assert event.text == Some("Hé")
  let assert #([done], <<>>) =
    events.split(<<rest:bits, "\"turn.done\",\"facts\":{}}\n\n":utf8>>)
  assert done.kind == "turn.done"
  assert done.text == None
}

pub fn a_secret_goes_only_over_https_or_to_this_computer_test() -> Nil {
  assert sign_in.safe("https://hub.example") == Ok(Nil)
  assert sign_in.safe("http://127.0.0.1:4000") == Ok(Nil)
  assert sign_in.safe("http://localhost:4000") == Ok(Nil)
  assert sign_in.safe("http://hub.example")
    == Error(sign_in.NotEncrypted("http://hub.example"))
  assert sign_in.safe("http://localhost.example")
    == Error(sign_in.NotEncrypted("http://localhost.example"))
  assert sign_in.safe("hub.example")
    == Error(sign_in.NotAnAddress("hub.example"))
}

/// A title is text of a person or a model, so it stays on its own line.
pub fn a_listed_conversation_is_one_line_test() -> Nil {
  let body =
    "{\"sessions\":[{\"name\":\"orders\",\"team\":\"ops\",\"title\":\"a\\nb\\u001b[2K\",\"last_message_at\":\"t\"}],\"next_cursor\":\"n1\"}"
  let assert Ok(#([found], Some("n1"))) =
    json.parse(body, conversation.list_decoder())
  assert view.listed(found) == "orders --team ops  t  a\\nb\\u{1B}[2K"
}
