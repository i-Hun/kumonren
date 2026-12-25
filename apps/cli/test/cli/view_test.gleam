import cli/command
import cli/conversation
import cli/events
import cli/sign_in
import cli/view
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
    )
  let shown = view.card(card, command.Place(Some("ops"), "orders"))
  assert !string.contains(shown, "\u{001b}")
  assert string.contains(shown, "kumoren approve orders --team ops a1 d1")
  assert string.contains(shown, "may have been done")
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
