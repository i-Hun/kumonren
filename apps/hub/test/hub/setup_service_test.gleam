//// A service of the setup page comes as a whole: what is stored of it is used
//// only when the environment has the rest.

import gleam/dict
import gleam/list
import gleam/option.{Some}
import hub/setup/environment
import hub/setup_support

/// The names of each service that may be off, and some that a save leaves to the
/// environment.
const services = [
  #(
    [
      #("KUMONREN_MATTERMOST_URL", "https://chat.example"),
      #("KUMONREN_MATTERMOST_TOKEN", "token"),
    ],
    ["KUMONREN_MATTERMOST_URL"],
  ),
  #(
    [
      #("KUMONREN_SLACK_APP_TOKEN", "xapp-1"),
      #("KUMONREN_SLACK_BOT_TOKEN", "xoxb-1"),
    ],
    ["KUMONREN_SLACK_BOT_TOKEN"],
  ),
  #(
    [
      #("KUMONREN_SPEECH_URL", "https://voice.example/v1"),
      #("KUMONREN_SPEECH_KEY", "speech"),
      #("KUMONREN_SPEECH_MODEL", "m"),
      #("KUMONREN_SPEECH_VOICE", "v"),
      #("KUMONREN_SPEECH_PRICE", "1"),
    ],
    ["KUMONREN_SPEECH_URL", "KUMONREN_SPEECH_KEY"],
  ),
  #(
    [
      #("KUMONREN_TRANSCRIPTION_URL", "https://voice.example/v1"),
      #("KUMONREN_TRANSCRIPTION_KEY", "transcription"),
      #("KUMONREN_TRANSCRIPTION_MODEL", "m"),
      #("KUMONREN_TRANSCRIPTION_PRICE", "1"),
    ],
    ["KUMONREN_TRANSCRIPTION_URL", "KUMONREN_TRANSCRIPTION_KEY"],
  ),
  #(
    [
      #("KUMONREN_LANGFUSE_URL", "https://traces.example"),
      #("KUMONREN_LANGFUSE_PUBLIC_KEY", "pk-1"),
      #("KUMONREN_LANGFUSE_SECRET_KEY", "sk-1"),
    ],
    ["KUMONREN_LANGFUSE_PUBLIC_KEY"],
  ),
]

pub fn a_part_of_a_service_is_used_only_beside_the_rest_test() -> Nil {
  let base = setup_support.settings()
  use #(whole, left_out) <- list.each(services)
  let part =
    dict.from_list(whole)
    |> dict.drop(left_out)
    |> dict.insert("KUMONREN_MODEL", "stored-model")
  let alone = environment.effective(part, base)
  let beside =
    environment.effective(
      part,
      environment.over(
        dict.from_list(
          list.map(whole, fn(one) { #(one.0, one.1 <> "-environment") }),
        ),
        base,
      ),
    )
  assert alone("KUMONREN_MODEL") == Some("stored-model")
  list.each(whole, fn(one) {
    assert alone(one.0) == base(one.0)
    assert beside(one.0)
      == Some(case list.contains(left_out, one.0) {
        True -> one.1 <> "-environment"
        False -> one.1
      })
  })
}

/// An address that was stored without its secret gets none of the environment.
pub fn a_secret_of_the_environment_goes_to_its_own_address_test() -> Nil {
  use #(address, secret) <- list.each([
    #("KUMONREN_MODEL_URL", "KUMONREN_MODEL_KEY"),
    #("KUMONREN_MATTERMOST_URL", "KUMONREN_MATTERMOST_TOKEN"),
    #("KUMONREN_SPEECH_URL", "KUMONREN_SPEECH_KEY"),
    #("KUMONREN_TRANSCRIPTION_URL", "KUMONREN_TRANSCRIPTION_KEY"),
    #("KUMONREN_LANGFUSE_URL", "KUMONREN_LANGFUSE_SECRET_KEY"),
  ])
  let whole = list.flat_map(services, fn(service) { service.0 })
  let inherited =
    environment.over(dict.from_list(whole), setup_support.settings())
  let got =
    environment.effective(
      dict.from_list([#(address, "https://stored.example")]),
      inherited,
    )
  assert got(address) == inherited(address)
  assert got(secret) == inherited(secret)
}
