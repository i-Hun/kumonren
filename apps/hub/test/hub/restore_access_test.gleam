//// What an administrator may have taken away since the backup does not work
//// again after a restore, and somebody can still sign in to give it back.

import directory_settings
import gleam/http.{Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/emergency
import hub/emergency_support
import hub/operator.{Restored}
import hub/sign_in_settings_support.{type World} as fixture
import sign_in_providers

fn change(
  world: World,
  browser: Browser,
  more: List(#(String, Json)),
) -> #(Int, String) {
  let path = "sign-in-providers/" <> world.name
  fixture.send(world, browser, Put, path, Some(fixture.form(world, more)))
}

pub fn directory_keys_and_providers_need_an_administrator_again_test() -> Nil {
  use world <- fixture.world
  let assert #(200, _) = change(world, world.admin, [])
  let assert 201 =
    fixture.send(world, world.admin, Post, "directory-keys", None).0
  let assert Ok([_]) = directory_settings.keys(world.database)
  let assert Ok([before]) = sign_in_providers.all(world.database)
  assert before.enabled

  let assert Ok(report) = operator.run(world.database, Restored(None))
  assert string.contains(report, "\ndirectory keys: 1 deleted\n")
  assert string.contains(
    report,
    "\nsign-in providers: 1 switched off: "
      <> world.name
      <> ". Without another administrator, turn them on with `emergency on`\n",
  )
  assert directory_settings.keys(world.database) == Ok([])
  let assert Ok([after]) = sign_in_providers.all(world.database)
  assert !after.enabled
  // Whoever had the page open does not turn it on without seeing it off.
  assert after.revision != before.revision

  // Nobody has a browser session, and the provider of the environment may have
  // no administrator: the emergency account turns the provider on again.
  assert fixture.status_of(world, world.admin.cookie) == 401
  let assert Ok(_) = emergency.switch(world.database, on: True, company: True)
  let local = emergency_support.entered(world.context)
  let assert #(200, body) =
    fixture.send(world, local, Get, "sign-in-settings", None)
  assert string.contains(body, world.name)
  let assert #(200, _) =
    change(world, local, [
      #("client_secret", json.null()),
      #("revision", json.int(after.revision)),
    ])
  let assert Ok(providers) = sign_in_providers.all(world.database)
  assert list.map(providers, fn(one) { one.enabled }) == [True]
  let assert Ok(_) = emergency.switch(world.database, on: False, company: True)
  Nil
}
