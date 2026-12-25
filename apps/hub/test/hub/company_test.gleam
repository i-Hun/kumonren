import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{type Company, Company, Invalid, Missing, Served}
import people

const grant_secret = "grant-0123456789abcdef0123456789abcdef"

const settings = [
  #("KUMOREN_OIDC_ISSUER", "https://login.example/realms/acme"),
  #("KUMOREN_OIDC_CLIENT_ID", "kumoren"),
  #("KUMOREN_OIDC_CLIENT_SECRET", "client-secret"),
  #("KUMOREN_PUBLIC_URL", "https://kumoren.acme.example"),
  #("KUMOREN_GRANT_SECRET", grant_secret),
]

const callback = "KUMOREN_OIDC_CALLBACK_PATH"

fn read(
  values: List(#(String, String)),
) -> Result(Option(Company), company.Problem) {
  company.read(fn(name) { list.key_find(values, name) })
}

pub fn nothing_set_means_one_local_user_test() -> Nil {
  assert read([]) == Ok(None)
  // Compose passes a setting that nobody made as an empty text.
  let empty = list.map(settings, fn(setting) { #(setting.0, "") })
  let optional = [
    #("KUMOREN_OIDC_SCOPES", ""),
    #(callback, ""),
    #("KUMOREN_ADMISSION", ""),
    #("KUMOREN_FIRST_ADMINISTRATOR", ""),
  ]
  assert read(list.append(optional, empty)) == Ok(None)
}

pub fn a_company_has_its_provider_test() -> Nil {
  let assert Ok(Some(Company(settings: found, door: _))) =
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

fn door(values: List(#(String, String))) -> people.Door {
  let assert Ok(Some(Company(door:, ..))) = read(list.append(values, settings))
  door
}

pub fn the_installation_decides_who_enters_test() -> Nil {
  let everybody = people.Everybody(first_administrator: None)
  assert door([]) == everybody
  assert door([
      #("KUMOREN_ADMISSION", ""),
      #("KUMOREN_FIRST_ADMINISTRATOR", ""),
    ])
    == everybody
  assert door([#("KUMOREN_ADMISSION", "everybody")]) == everybody
  assert door([#("KUMOREN_ADMISSION", "approval")])
    == people.ApprovedOnly(first_administrator: None)
  let named = #("KUMOREN_FIRST_ADMINISTRATOR", "subject-1")
  assert door([named])
    == people.Everybody(first_administrator: Some("subject-1"))
  assert door([named, #("KUMOREN_ADMISSION", "approval")])
    == people.ApprovedOnly(first_administrator: Some("subject-1"))
}

pub fn an_unclear_admission_is_refused_test() -> Nil {
  use value <- list.each(["Approval", "approved", "none", " "])
  assert read([#("KUMOREN_ADMISSION", value), ..settings])
    == Error(Invalid("KUMOREN_ADMISSION"))
}

/// The end of a line from a file: no subject would ever be equal to it.
pub fn a_first_administrator_with_space_around_it_is_refused_test() -> Nil {
  use value <- list.each(["subject-1\n", "subject-1 ", "\tsubject-1", " "])
  assert read([#("KUMOREN_FIRST_ADMINISTRATOR", value), ..settings])
    == Error(Invalid("KUMOREN_FIRST_ADMINISTRATOR"))
}

pub fn an_admission_without_a_provider_is_refused_test() -> Nil {
  use setting <- list.each([
    #("KUMOREN_ADMISSION", "approval"),
    #("KUMOREN_ADMISSION", "everybody"),
    #("KUMOREN_FIRST_ADMINISTRATOR", "subject-1"),
  ])
  assert read([setting]) == Error(Missing("KUMOREN_OIDC_ISSUER"))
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

/// Without a company too: the local user connects accounts on this computer.
pub fn the_public_address_is_where_a_provider_sends_back_test() -> Nil {
  let read = fn(url) {
    company.public_url(fn(name) {
      case name {
        "KUMOREN_PUBLIC_URL" -> Ok(url)
        _ -> Error(Nil)
      }
    })
  }
  assert read("") == Ok(None)
  use url <- list.each(["https://hub.example", "http://localhost:4000"])
  assert read(url) == Ok(Some(url))
  use url <- list.each([
    "http://hub.example", "https://hub.example/", "http://localhost:4000/",
    "http://localhost:4000@evil.example", "hub.example",
  ])
  assert read(url) == Error(Invalid("KUMOREN_PUBLIC_URL"))
}

pub fn the_grant_secret_is_long_and_not_the_one_of_the_client_test() -> Nil {
  let name = "KUMOREN_GRANT_SECRET"
  assert read(list.key_set(settings, name, "short")) == Error(Invalid(name))
  let shared =
    list.key_set(settings, "KUMOREN_OIDC_CLIENT_SECRET", grant_secret)
  assert read(shared) == Error(Invalid(name))
}

/// The address where the provider sends the browser back.
fn redirect_uri(
  settings: List(#(String, String)),
) -> Result(String, company.Problem) {
  use found <- result.map(read(settings))
  let assert Some(found) = found
  found.settings.redirect_uri
}

pub fn the_callback_path_is_a_setting_test() -> Nil {
  let host = "https://kumoren.acme.example"
  assert redirect_uri(settings) == Ok(host <> "/auth/callback")
  assert redirect_uri([#(callback, ""), ..settings])
    == Ok(host <> "/auth/callback")
  use path <- list.each([
    "/oauth2/callback",
    "/oidc/callback/",
    "/A-z_0.9~",
    // Neighbours of the paths that the hub serves.
    "/login/oauth2/code/acme",
    "/api/auth/callback/acme",
    "/teams/oauth2/callback",
  ])
  assert redirect_uri([#(callback, path), ..settings]) == Ok(host <> path)
}

pub fn the_routes_get_the_segments_of_the_callback_path_test() -> Nil {
  assert company.callback_path(None) == ["auth", "callback"]
  use #(path, segments) <- list.each([
    #("", ["auth", "callback"]),
    #("/oauth2/callback", ["oauth2", "callback"]),
    #("/oidc/callback/", ["oidc", "callback"]),
  ])
  let assert Ok(found) = read([#(callback, path), ..settings])
  assert company.callback_path(found) == segments
}

pub fn a_callback_path_alone_is_not_the_local_user_test() -> Nil {
  assert read([#(callback, "/oauth2/callback")])
    == Error(Missing("KUMOREN_OIDC_ISSUER"))
}

pub fn a_callback_path_that_is_not_plain_is_refused_test() -> Nil {
  use path <- list.each([
    "/", "//", "callback", "auth/callback", "//host/x", "/a//b", "/a//", "/./a",
    "/a/../b", "/a/..", "/a?b", "/a#b", "/a%2Fb", "/a b", "/a\n", "/a\\b",
    "/a:b", "/\u{00E4}", "https://x/y",
  ])
  assert read([#(callback, path), ..settings]) == Error(Invalid(callback))
}

pub fn a_callback_path_that_the_hub_serves_is_refused_test() -> Nil {
  use path <- list.each([
    "/login", "/login/", "/login/company", "/login/background", "/background",
    "/logout", "/session/callback", "/teams/x", "/app/callback",
    "/api/v1/callback", "/healthz", "/.well-known/jwks.json",
    "/internal/v1/turns/claim",
  ])
  assert read([#(callback, path), ..settings]) == Error(Served(callback))
}
