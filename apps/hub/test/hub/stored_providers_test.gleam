//// The settings of a provider that an administrator keeps, and its secret.

import exception
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company
import hub/provider_reseal
import hub/sign_in_settings_support as fixture
import hub/stored_providers
import hub/support
import mcp_hub
import mcp_vault
import people
import sign_in_providers.{type Stored}

fn stored(sealed_secret: BitArray) -> Stored {
  let name = string.lowercase(support.fresh("p"))
  sign_in_providers.stored(
    name,
    "Partners",
    "https://" <> name <> ".example",
    "hub-at-partner",
    sealed_secret,
    "email offline_access",
    "access_type=offline",
    "hd=partner.example",
    False,
    True,
    0,
  )
}

pub fn a_provider_is_read_like_that_of_the_environment_test() -> Nil {
  let one = stored(<<>>)
  let assert Ok(company) =
    stored_providers.read(fixture.reader(), one, "partner-secret")
  assert company.settings
    == people.Settings(
      issuer: one.issuer,
      client_id: "hub-at-partner",
      client_secret: "partner-secret",
      redirect_uri: "https://hub.example/auth/callback",
      scopes: ["email", "offline_access"],
      params: [#("access_type", "offline")],
      required_claim: Some(#("hd", "partner.example")),
      grant_secret: "abcdefghijklmnopqrstuvwxyz123456",
    )
  assert company.door == people.ApprovedOnly(first_administrator: None)
  // Whoever runs that provider must not open the grants of the hub.
  assert stored_providers.read(
      fixture.reader(),
      one,
      "abcdefghijklmnopqrstuvwxyz123456",
    )
    == Error(stored_providers.Unusable("client_secret"))
}

pub fn a_secret_opens_only_for_its_provider_test() -> Nil {
  let get = fixture.reader()
  let assert Ok(vault) = stored_providers.vault(get)
  let one = stored(<<>>)
  let assert Ok(sealed) = stored_providers.seal(vault, one, "partner-secret")
  assert stored_providers.open(vault, sealed) == Ok("partner-secret")
  assert stored_providers.sealed_again(vault, sealed) == Ok(None)
  let other = stored(sealed.sealed_secret)
  assert stored_providers.open(vault, other)
    == Error(stored_providers.KeyClosed)
}

/// A session of its people is not over because a secret cannot be opened: the
/// provider is still there and gives no answer.
pub fn a_provider_with_a_closed_secret_stays_and_is_silent_test() -> Nil {
  use database <- support.with_database
  let one = stored(<<1, 2, 3>>)
  let assert Ok(Some(_)) = sign_in_providers.save(database, one, None)
  use <- exception.defer(fn() {
    let assert Ok(_) = sign_in_providers.remove(database, one.name)
  })
  let assert Ok(Some(company)) = company.read(fixture.reader())
  let first =
    people.provider(company.settings)
    |> stored_providers.beside(database, fixture.reader())
  let assert Ok(Some(silent)) = sign_in_providers.of_issuer(first, one.issuer)
  let assert Error(people.TryAgain(_)) =
    people.sign_in_url(silent, people.new_attempt())
  let assert Ok(None) =
    sign_in_providers.of_issuer(first, "https://nobody.example")
  Nil
}

pub fn secrets_follow_the_secret_of_the_vault_test() -> Nil {
  use database <- support.with_database
  let old = string.repeat("o", 32)
  let new = string.repeat("n", 32)
  let assert Ok(before) = mcp_hub.vault(old)
  let assert Ok(renewed) = mcp_hub.vault(new)
  let assert Ok(both) = mcp_vault.accept_previous_secret(renewed, old)
  let one = stored(<<>>)
  let assert Ok(sealed) = stored_providers.seal(before, one, "partner-secret")
  let lost = stored(<<1, 2, 3>>)
  list.each([sealed, lost], fn(one) {
    let assert Ok(Some(_)) = sign_in_providers.save(database, one, None)
  })
  use <- exception.defer(fn() {
    let assert Ok(_) = sign_in_providers.remove(database, sealed.name)
    let assert Ok(_) = sign_in_providers.remove(database, lost.name)
  })
  let assert Ok(report) = provider_reseal.with_sites(database, both)
  assert string.contains(
    report,
    "Secrets of sign-in providers sealed again: 1.\nLeft, run again or store it again: "
      <> lost.name,
  )
  let assert Ok(all) = sign_in_providers.all(database)
  let assert Ok(kept) = list.find(all, fn(one) { one.name == sealed.name })
  let assert Ok(after) = mcp_hub.vault(new)
  assert stored_providers.open(after, kept) == Ok("partner-secret")
}
