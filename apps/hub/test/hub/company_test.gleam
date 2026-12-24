import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{Invalid, Missing}
import people

const grant_secret = "grant-0123456789abcdef0123456789abcdef"

const settings = [
  #("KUMOREN_OIDC_ISSUER", "https://login.example/realms/acme"),
  #("KUMOREN_OIDC_CLIENT_ID", "kumoren"),
  #("KUMOREN_OIDC_CLIENT_SECRET", "client-secret"),
  #("KUMOREN_PUBLIC_URL", "https://kumoren.acme.example"),
  #("KUMOREN_GRANT_SECRET", grant_secret),
]

fn read(
  values: List(#(String, String)),
) -> Result(Option(people.Settings), company.Problem) {
  company.read(fn(name) { list.key_find(values, name) })
}

pub fn nothing_set_means_one_local_user_test() -> Nil {
  assert read([]) == Ok(None)
  // Compose passes a setting that nobody made as an empty text.
  let empty = list.map(settings, fn(setting) { #(setting.0, "") })
  assert read([#("KUMOREN_OIDC_SCOPES", ""), ..empty]) == Ok(None)
}

pub fn a_company_has_its_provider_test() -> Nil {
  let assert Ok(Some(found)) =
    read([#("KUMOREN_OIDC_SCOPES", "offline_access email"), ..settings])
  assert found
    == people.Settings(
      issuer: "https://login.example/realms/acme",
      client_id: "kumoren",
      client_secret: "client-secret",
      redirect_uri: "https://kumoren.acme.example/auth/callback",
      scopes: ["offline_access", "email"],
      grant_secret:,
    )
}

pub fn a_part_of_the_settings_is_not_the_local_user_test() -> Nil {
  use #(name, _) <- list.each(settings)
  let assert Ok(#(_, rest)) = list.key_pop(settings, name)
  assert read(rest) == Error(Missing(name))
}

pub fn an_open_or_unclear_address_is_refused_test() -> Nil {
  use name <- list.each(["KUMOREN_OIDC_ISSUER", "KUMOREN_PUBLIC_URL"])
  use address <- list.each([
    "http://login.example",
    "login.example",
    "https://",
    "https://login.example?tenant=1",
    "https://login.example#part",
    "https://person@login.example",
  ])
  assert result.is_error(read(list.key_set(settings, name, address)))
}

pub fn the_hub_has_a_host_of_its_own_test() -> Nil {
  use address <- list.each([
    "https://acme.example/",
    "https://acme.example/kumoren",
  ])
  assert read(list.key_set(settings, "KUMOREN_PUBLIC_URL", address))
    == Error(Invalid("KUMOREN_PUBLIC_URL"))
}

pub fn the_grant_secret_is_long_and_not_the_one_of_the_client_test() -> Nil {
  let name = "KUMOREN_GRANT_SECRET"
  assert read(list.key_set(settings, name, "short")) == Error(Invalid(name))
  let shared =
    list.key_set(settings, "KUMOREN_OIDC_CLIENT_SECRET", grant_secret)
  assert read(shared) == Error(Invalid(name))
}
