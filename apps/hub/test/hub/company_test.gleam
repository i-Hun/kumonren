import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{Invalid, Missing, Served}
import people

const grant_secret = "grant-0123456789abcdef0123456789abcdef"

const settings = [
  #("KUMONREN_OIDC_ISSUER", "https://login.example/realms/acme"),
  #("KUMONREN_OIDC_CLIENT_ID", "kumonren"),
  #("KUMONREN_OIDC_CLIENT_SECRET", "client-secret"),
  #("KUMONREN_PUBLIC_URL", "https://kumonren.acme.example"),
  #("KUMONREN_GRANT_SECRET", grant_secret),
]

const callback = "KUMONREN_OIDC_CALLBACK_PATH"

fn read(
  values: List(#(String, String)),
) -> Result(Option(people.Settings), company.Problem) {
  company.read(fn(name) { list.key_find(values, name) |> option.from_result })
}

pub fn nothing_set_means_one_local_user_test() -> Nil {
  assert read([]) == Ok(None)
  // Compose passes a setting that nobody made as an empty text.
  let empty = list.map(settings, fn(setting) { #(setting.0, "") })
  assert read([#("KUMONREN_OIDC_SCOPES", ""), #(callback, ""), ..empty])
    == Ok(None)
}

pub fn a_company_has_its_provider_test() -> Nil {
  let assert Ok(Some(found)) =
    read([#("KUMONREN_OIDC_SCOPES", "offline_access email"), ..settings])
  assert found
    == people.Settings(
      issuer: "https://login.example/realms/acme",
      client_id: "kumonren",
      client_secret: "client-secret",
      redirect_uri: "https://kumonren.acme.example/auth/callback",
      scopes: ["offline_access", "email"],
      params: [],
      required_claim: None,
      grant_secret:,
    )
}

pub fn a_provider_gets_more_parameters_and_must_say_a_claim_test() -> Nil {
  let assert Ok(Some(found)) =
    read([
      #("KUMONREN_OIDC_PARAMS", " access_type=offline  prompt=consent "),
      #("KUMONREN_OIDC_REQUIRED_CLAIM", "department=Sales and=support"),
      ..settings
    ])
  assert found.params == [#("access_type", "offline"), #("prompt", "consent")]
  assert found.required_claim == Some(#("department", "Sales and=support"))
}

pub fn a_setting_that_says_nothing_clear_is_refused_test() -> Nil {
  use #(name, value) <- list.each([
    #("KUMONREN_OIDC_PARAMS", "prompt"),
    #("KUMONREN_OIDC_PARAMS", "prompt="),
    #("KUMONREN_OIDC_PARAMS", "=consent"),
    #("KUMONREN_OIDC_PARAMS", "prompt=consent prompt=login"),
    #("KUMONREN_OIDC_PARAMS", "state=mine"),
    #("KUMONREN_OIDC_PARAMS", "code_challenge_method=plain"),
    #("KUMONREN_OIDC_PARAMS", "redirect_uri=https://other.example"),
    #("KUMONREN_OIDC_REQUIRED_CLAIM", "hd"),
    #("KUMONREN_OIDC_REQUIRED_CLAIM", "hd="),
    #("KUMONREN_OIDC_REQUIRED_CLAIM", "=acme.example"),
  ])
  assert read([#(name, value), ..settings]) == Error(Invalid(name))
}

pub fn a_part_of_the_settings_is_not_the_local_user_test() -> Nil {
  use #(name, _) <- list.each(settings)
  let assert Ok(#(_, rest)) = list.key_pop(settings, name)
  assert read(rest) == Error(Missing(name))
}

pub fn an_open_or_unclear_address_is_refused_test() -> Nil {
  use name <- list.each(["KUMONREN_OIDC_ISSUER", "KUMONREN_PUBLIC_URL"])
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
    "https://acme.example/kumonren",
  ])
  assert read(list.key_set(settings, "KUMONREN_PUBLIC_URL", address))
    == Error(Invalid("KUMONREN_PUBLIC_URL"))
}

/// Without a company too: the local user connects accounts on this computer.
pub fn the_public_address_is_where_a_provider_sends_back_test() -> Nil {
  let read = fn(url) {
    company.public_url(fn(name) {
      case name {
        "KUMONREN_PUBLIC_URL" -> Some(url)
        _ -> None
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
  assert read(url) == Error(Invalid("KUMONREN_PUBLIC_URL"))
}

pub fn the_grant_secret_is_long_and_not_the_one_of_the_client_test() -> Nil {
  let name = "KUMONREN_GRANT_SECRET"
  assert read(list.key_set(settings, name, "short")) == Error(Invalid(name))
  let shared =
    list.key_set(settings, "KUMONREN_OIDC_CLIENT_SECRET", grant_secret)
  assert read(shared) == Error(Invalid(name))
}

/// The address where the provider sends the browser back.
fn redirect_uri(
  settings: List(#(String, String)),
) -> Result(String, company.Problem) {
  use found <- result.map(read(settings))
  let assert Some(found) = found
  found.redirect_uri
}

pub fn the_callback_path_is_a_setting_test() -> Nil {
  let host = "https://kumonren.acme.example"
  assert redirect_uri(settings) == Ok(host <> "/auth/callback")
  assert redirect_uri([#(callback, ""), ..settings])
    == Ok(host <> "/auth/callback")
  use path <- list.each([
    "/oauth2/callback", "/oidc/callback/", "/A-z_0.9~",
    // Neighbours of the paths that the hub serves.
    "/login/oauth2/code/acme", "/api/auth/callback/acme",
    "/teams/oauth2/callback", "/login", "/logout", "/ask", "/login/accounts",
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
    == Error(Missing("KUMONREN_OIDC_ISSUER"))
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
    "/login/company", "/login/background", "/background", "/mattermost",
    "/session/callback", "/teams", "/teams/x", "/app/callback",
    "/api/v1/callback", "/healthz", "/.well-known/jwks.json",
    "/internal/v1/turns/claim",
  ])
  assert read([#(callback, path), ..settings]) == Error(Served(callback))
}
