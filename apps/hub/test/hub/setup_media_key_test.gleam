//// A key for voice that is not typed stays where it came from, and no save of
//// one tab undoes that of another.

import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/setup/environment
import hub/setup/flow
import hub/setup/media_settings.{Choice, Provider}
import hub/setup_support

const address = "https://voice.example/v1"

const url = "KUMONREN_SPEECH_URL"

const key = "KUMONREN_SPEECH_KEY"

fn inherited(at: String, secret: String) -> fn(String) -> Option(String) {
  environment.over(
    dict.from_list([
      #(url, at),
      #(key, secret),
      #("KUMONREN_SPEECH_MODEL", "m"),
      #("KUMONREN_SPEECH_VOICE", "first"),
      #("KUMONREN_SPEECH_PRICE", "1"),
    ]),
    setup_support.settings(),
  )
}

fn setup(
  stored: List(#(String, String)),
  saved: process.Subject(#(Int, List(String), List(#(String, String)))),
) -> flow.Setup {
  flow.Setup(
    environment: inherited(address, "first"),
    load: fn() { Ok(flow.Stored(dict.from_list(stored), [], 7, 7)) },
    store: fn(_) { panic as "not an unconditional save" },
    store_checked: fn(revision, replaced, values) {
      process.send(saved, #(revision, replaced, values))
      Ok(8)
    },
    probe: fn(_) { panic as "not a model check" },
    probe_langfuse: fn(_) { panic as "not a Langfuse check" },
    restart: fn() { Nil },
  )
}

fn voice(at: String) -> media_settings.Choice {
  Choice(
    media_settings.Speech,
    Some(Provider(url: at, model: "m", key: None, voice: "another", price: 1)),
  )
}

pub fn another_voice_leaves_the_key_to_the_environment_test() -> Nil {
  let saved = process.new_subject()
  assert flow.save_media(setup([], saved), voice(address)) == Ok(8)
  let assert Ok(#(7, replaced, values)) = process.receive(saved, 0)
  assert replaced == [url, key]
  let effective =
    environment.effective(
      dict.from_list(values),
      inherited("https://two.example/v1", "second"),
    )
  assert effective("KUMONREN_SPEECH_VOICE") == Some("another")
  assert effective(url) == Some("https://two.example/v1")
  assert effective(key) == Some("second")
}

pub fn a_stored_key_stays_as_it_is_stored_test() -> Nil {
  let saved = process.new_subject()
  let setup = setup([#(url, address), #(key, "stored")], saved)
  assert flow.save_media(setup, voice(address)) == Ok(8)
  let assert Ok(#(7, [], values)) = process.receive(saved, 0)
  assert list.key_find(values, url) == Ok(address)
  assert list.key_find(values, key) == Error(Nil)
}

pub fn a_voice_is_not_saved_over_another_save_test() -> Nil {
  let setup =
    flow.Setup(..setup([], process.new_subject()), store_checked: fn(_, _, _) {
      Error(flow.StoreChanged)
    })
  assert flow.save_media(setup, voice(address)) == Error(flow.Changed)
}
