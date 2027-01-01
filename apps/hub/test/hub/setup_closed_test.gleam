//// What a personal installation stored follows a change of the secret that seals
//// it. What was left behind can be entered again.

import exception
import gleam/dict
import gleam/http.{Get}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/api_session_support
import hub/mcp/operator
import hub/mcp/settings
import hub/openapi
import hub/setup/draft
import hub/setup/environment
import hub/setup/flow
import hub/setup/service
import hub/setup_support
import hub/setup_vault
import hub/support
import installation
import mcp_hub
import mcp_vault
import pog

const address = "https://stored.example/v1"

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

/// A model, a bot and a voice, stored under the old secret.
fn with_stored(run: fn(pog.Connection) -> Nil) -> Nil {
  use database <- support.with_database
  let save = fn(values) {
    let assert Ok(before) = installation.load(database, seals("o"))
    let assert Ok(_) =
      installation.save_if_current(
        database,
        seals("o"),
        revision: before.revision,
        replaced: installation.names(),
        values:,
      )
    Nil
  }
  use <- exception.defer(fn() { save([]) })
  save([
    #("KUMONREN_MODEL", "stored-model"),
    #("KUMONREN_MODEL_URL", address),
    #("KUMONREN_MODEL_KEY", "stored-key"),
    #("KUMONREN_TELEGRAM_TOKEN", "1:stored"),
    #("KUMONREN_SPEECH_URL", address),
    #("KUMONREN_SPEECH_KEY", "stored-voice"),
  ])
  run(database)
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
    "Settings of the installation sealed again: 3.",
  )
  assert installation.load(database, seals("n")) == Ok(before)
  assert string.contains(
    reseal(vault),
    "Settings of the installation sealed again: 0.",
  )
}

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
      ]),
      openapi.Flag(False),
    )

  // A key of the environment never goes to an address that lost its own.
  let assert Ok(#(stored, _)) = flow.read(setup)
  let effective =
    environment.effective(
      stored.values,
      environment.over(
        dict.from_list([
          #("KUMONREN_SPEECH_URL", "https://environment.example/v1"),
          #("KUMONREN_SPEECH_KEY", "environment"),
        ]),
        under("n"),
      ),
    )
  assert effective("KUMONREN_SPEECH_URL")
    == Some("https://environment.example/v1")

  let assert Ok(_) =
    flow.save_model(
      setup,
      draft.Model(
        url: address,
        model: "m",
        key: Some("typed"),
        profile: None,
        numbers: [],
      ),
    )
  let assert Ok(_) = flow.save_chat(setup, draft.AllOff)
  assert unreadable()
    == #(
      openapi.Array([openapi.Text("KUMONREN_SPEECH_KEY")]),
      openapi.Flag(True),
    )
  let assert Ok(saved) = installation.load(database, seals("n"))
  assert dict.get(saved.values, "KUMONREN_MODEL_KEY") == Ok("typed")
  assert list.contains(saved.closed, "KUMONREN_SPEECH_KEY")
}
