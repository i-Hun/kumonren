//// What a personal installation stored follows a change of the secret that seals
//// it. What was left behind can be entered again.

import exception
import gleam/dict
import gleam/erlang/process
import gleam/http.{Get}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/api_session_support
import hub/config
import hub/mcp/operator
import hub/mcp/settings
import hub/openapi
import hub/setup/draft
import hub/setup/environment
import hub/setup/flow
import hub/setup/media_settings.{Choice, Provider}
import hub/setup/service
import hub/setup_support
import hub/setup_vault
import hub/support
import installation
import mcp_hub
import mcp_vault
import pog

const prices = [#("input_price", 1_000_000), #("output_price", 2_000_000)]

const address = "https://stored.example/v1"

const voice_address = "https://api.openai.com/v1"

fn under(secret: String) -> fn(String) -> Option(String) {
  environment.over(
    dict.from_list([#("KUMONREN_MCP_SECRET", string.repeat(secret, 32))]),
    setup_support.settings(),
  )
}

fn seals(secret: String) -> installation.Seals {
  let assert Ok(seals) = setup_vault.seals(under(secret))
  seals
}

fn setup(database: pog.Connection, secret: String) -> flow.Setup {
  let get = under(secret)
  flow.Setup(..service.live(get).setup(database, seals(secret)), probe: fn(_) {
    Ok(Nil)
  })
}

const model = [
  #("KUMONREN_MODEL", "stored-model"),
  #("KUMONREN_MODEL_URL", address),
  #("KUMONREN_MODEL_KEY", "stored-key"),
]

const telegram = [#("KUMONREN_TELEGRAM_TOKEN", "1:stored")]

/// As the web stores them: each with all its settings.
const voices = [
  #("KUMONREN_SPEECH_URL", voice_address),
  #("KUMONREN_SPEECH_KEY", "stored-voice"),
  #("KUMONREN_SPEECH_MODEL", "m"),
  #("KUMONREN_SPEECH_VOICE", "v"),
  #("KUMONREN_SPEECH_PRICE", "1"),
  #("KUMONREN_TRANSCRIPTION_URL", voice_address),
  #("KUMONREN_TRANSCRIPTION_KEY", "stored-ear"),
  #("KUMONREN_TRANSCRIPTION_MODEL", "m"),
  #("KUMONREN_TRANSCRIPTION_PRICE", "1"),
]

fn store(
  database: pog.Connection,
  secret: String,
  replaced: List(String),
  values: List(#(String, String)),
) -> Nil {
  let assert Ok(before) = installation.load(database, seals(secret))
  let assert Ok(_) =
    installation.save_if_current(
      database,
      seals(secret),
      revision: before.revision,
      replaced:,
      values:,
    )
  Nil
}

/// A model, a bot and both voices, stored under the old secret.
fn with_stored(run: fn(pog.Connection) -> Nil) -> Nil {
  use database <- support.with_database
  use <- exception.defer(fn() { store(database, "o", installation.names(), []) })
  let values = list.flatten([model, telegram, voices])
  store(database, "o", installation.names(), values)
  run(database)
}

/// What the hub starts with, which has to be what is stored.
fn started(
  database: pog.Connection,
  environment: fn(String) -> Option(String),
  secret: String,
) -> config.Config {
  let assert Ok(stored) = installation.load(database, seals(secret))
  let applied = process.new_subject()
  let assert Ok(found) =
    environment.use_stored(environment, stored.values, fn() {
      process.send(applied, Nil)
    })
  assert process.receive(applied, 0) == Ok(Nil)
  found
}

fn voice(service: media_settings.Service) -> media_settings.Choice {
  Choice(
    service,
    Some(Provider(voice_address, "m", Some("typed-voice"), "v", 1)),
  )
}

pub fn the_stored_settings_follow_the_secret_test() -> Nil {
  use database <- with_stored
  let assert Ok(before) = installation.load(database, seals("o"))
  let vault = fn() {
    let assert Ok(renewed) = mcp_hub.vault(string.repeat("n", 32))
    let assert Ok(both) =
      mcp_vault.accept_previous_secret(renewed, string.repeat("o", 32))
    Ok(both)
  }
  let reseal = fn(vault: fn() -> Result(mcp_hub.Vault, settings.SecretError)) {
    let airflows = operator.Airflows(fn(_) { None }, fn(token) { token })
    let assert Ok(report) =
      operator.run(
        database,
        vault,
        fn() { panic as "no certificate is read" },
        airflows,
        operator.ResealKeys,
      )
    report
  }
  // Without the previous secret nothing opens them, and each is named.
  let alone = fn() {
    let assert Ok(renewed) = mcp_hub.vault(string.repeat("n", 32))
    Ok(renewed)
  }
  assert string.contains(
    reseal(alone),
    "Settings of the installation sealed again: 0.\nLeft, run again or store it again: KUMONREN_MODEL_KEY",
  )
  assert string.contains(
    reseal(vault),
    "Settings of the installation sealed again: 4.",
  )
  assert installation.load(database, seals("n")) == Ok(before)
  assert string.contains(
    reseal(vault),
    "Settings of the installation sealed again: 0.",
  )
}

/// A model that is not the connected one takes both prices.
const priced = [#("input_price", 3), #("output_price", 4)]

pub fn what_does_not_open_is_named_and_stored_again_test() -> Nil {
  use database <- with_stored
  let setup = setup(database, "n")
  let hub = support.hub(database, None) |> setup_support.with_setup(setup)
  let local = api_session_support.sign_in(hub)
  let unreadable = fn() {
    let #(status, body) =
      support.send(hub, api_session_support.ask(local, Get, "/api/v1/setup"))
    assert status == 200
    assert !string.contains(body, "stored-key")
    let body = openapi.parse(body)
    #(openapi.at(body, ["unreadable"]), openapi.at(body, ["connected"]))
  }
  assert unreadable()
    == #(
      openapi.Array([
        openapi.Text("KUMONREN_MODEL_KEY"),
        openapi.Text("KUMONREN_SPEECH_KEY"),
        openapi.Text("KUMONREN_TELEGRAM_TOKEN"),
        openapi.Text("KUMONREN_TRANSCRIPTION_KEY"),
      ]),
      openapi.Flag(False),
    )

  // Nothing of a closed service stands beside what the environment has of it.
  let assert Ok(#(stored, _)) = flow.read(setup)
  let inherited =
    environment.over(
      dict.from_list([
        #("KUMONREN_SPEECH_URL", "https://environment.example/v1"),
        #("KUMONREN_SPEECH_KEY", "environment"),
        #("KUMONREN_SPEECH_MODEL", "environment-model"),
        #("KUMONREN_SPEECH_VOICE", "environment-voice"),
        #("KUMONREN_SPEECH_PRICE", "2"),
      ]),
      under("n"),
    )
  let effective = environment.effective(stored.values, inherited)
  list.each(list.append(model, voices), fn(one) {
    assert effective(one.0) == inherited(one.0)
  })

  let assert Ok(_) =
    flow.save_model(
      setup,
      draft.Model(
        url: address,
        model: "m",
        key: Some("typed"),
        profile: None,
        numbers: priced,
      ),
    )
  let assert Ok(_) = flow.save_chat(setup, draft.AllOff)
  assert unreadable()
    == #(
      openapi.Array([
        openapi.Text("KUMONREN_SPEECH_KEY"),
        openapi.Text("KUMONREN_TRANSCRIPTION_KEY"),
      ]),
      openapi.Flag(True),
    )
  let assert Ok(saved) = installation.load(database, seals("n"))
  assert dict.get(saved.values, "KUMONREN_MODEL_KEY") == Ok("typed")
  assert list.contains(saved.closed, "KUMONREN_SPEECH_KEY")
}

/// One voice that does not open holds back neither the start nor a save of
/// anything else, whatever is repaired first.
pub fn voices_that_do_not_open_hold_nothing_back_test() -> Nil {
  use database <- with_stored
  let saves = [
    fn(setup) {
      flow.save_model(setup, draft.Model(address, "m", Some("k"), None, priced))
    },
    flow.save_chat(_, draft.Telegram(Some("2:typed"))),
    flow.save_media(_, voice(media_settings.Speech)),
    flow.save_media(_, voice(media_settings.Transcription)),
  ]
  use order <- list.each(list.permutations(saves))
  store(database, "o", installation.names(), voices)
  store(database, "n", [], list.append(model, telegram))
  let before = started(database, under("n"), "n")
  assert before.model == "stored-model"
  assert list.length(before.chats) == 1
  assert before.media.speaker == None
  assert before.media.transcriber == None
  list.each(order, fn(save) {
    let assert Ok(_) = save(setup(database, "n"))
    started(database, under("n"), "n")
  })
  let after = started(database, under("n"), "n")
  assert after.model == "m"
  assert after.media.speaker != None
  assert after.media.transcriber != None
  let assert Ok(stored) = installation.load(database, seals("n"))
  assert stored.closed == []
}

/// What was chosen for a service of the environment waits for it when the
/// service goes from there.
pub fn a_voice_chosen_for_the_environment_goes_with_it_test() -> Nil {
  use database <- with_stored
  store(database, "o", installation.names(), list.append(model, telegram))
  let with_voice =
    environment.over(dict.from_list(list.take(voices, 5)), under("o"))
  let other =
    Choice(
      media_settings.Speech,
      Some(Provider(voice_address, "other", None, "another", 1)),
    )
  let chosen =
    flow.Setup(..setup(database, "o"), environment: with_voice)
    |> flow.save_media(other)
  let assert Ok(_) = chosen
  let assert Some(speaker) = started(database, with_voice, "o").media.speaker
  assert speaker.model == "other"

  // Compose passes an empty value for a setting that is removed.
  let removed =
    environment.over(
      dict.from_list(list.map(list.take(voices, 5), fn(one) { #(one.0, "") })),
      under("o"),
    )
  use without <- list.each([under("o"), removed])
  let found = started(database, without, "o")
  assert found.model == "stored-model"
  assert list.length(found.chats) == 1
  assert found.media.speaker == None
  let setup = flow.Setup(..setup(database, "o"), environment: without)
  let assert Ok(_) = flow.save_chat(setup, draft.Telegram(Some("2:typed")))
  Nil
}
