//// A company whose administrator adds a second provider of sign-in. The second
//// one is a stand-in too, but which providers are on is read from the database.

import exception
import gleam/dict
import gleam/http.{type Method, Get}
import gleam/http/response
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/action_log_support as log
import hub/api_session_support.{type Browser}
import hub/context.{type Context, Context}
import hub/first_administrator
import hub/router
import hub/setup/service
import hub/support
import people
import pog
import rights
import sign_in_providers
import wisp.{type Response}
import wisp/simulate

pub const vault_secret = "ssssssssssssssssssssssssssssssss"

pub const client_secret = "partner-client-secret"

const page = "https://partner.example/authorize?state="

pub type World {
  World(
    database: pog.Connection,
    context: Context,
    admin: Browser,
    admin_id: String,
    /// The second provider, its issuer and the subject whom it knows.
    name: String,
    issuer: String,
    subject: String,
  )
}

/// As `support.settings`, with a company sign-in and a vault.
pub fn reader() -> fn(String) -> Option(String) {
  support.settings()
  |> dict.from_list
  |> dict.merge(
    dict.from_list([
      #("KUMONREN_OIDC_ISSUER", "https://login.example"),
      #("KUMONREN_OIDC_CLIENT_ID", "kumonren"),
      #("KUMONREN_OIDC_CLIENT_SECRET", "client-secret"),
      #("KUMONREN_PUBLIC_URL", "https://hub.example"),
      #("KUMONREN_GRANT_SECRET", "abcdefghijklmnopqrstuvwxyz123456"),
      #("KUMONREN_MCP_SECRET", vault_secret),
    ]),
  )
  |> support.reader
}

/// Both providers know the administrator's subject, each as somebody else.
pub fn world(run: fn(World) -> Nil) -> Nil {
  use database <- support.with_database
  let #(context, admin, admin_id) =
    support.hub(database, None) |> api_session_support.company("Admin")
  let assert Ok(person) =
    people.find_person(context.people, person_id: admin_id)
  let name = support.fresh("partner") |> string.lowercase
  let issuer = "https://" <> name <> ".example"
  let subject = person.subject
  let context =
    Context(
      ..context,
      company: option.map(context.company, with_partner(
        database,
        _,
        issuer,
        subject,
      )),
      installation: service.Dependencies(
        ..context.installation,
        setting: reader(),
      ),
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = sign_in_providers.remove(database, name)
    let assert Ok(_) =
      pog.query("delete from directory.settings") |> pog.execute(database)
    let assert Ok(_) =
      pog.query("delete from directory.access_key") |> pog.execute(database)
    let _ =
      rights.remove_person(
        rights.postgres(database),
        member: admin_id,
        by: "installation",
      )
  })
  let assert Ok(Nil) = first_administrator.appoint(database, admin_id)
  run(World(database:, context:, admin:, admin_id:, name:, issuer:, subject:))
}

pub fn with_partner(
  database: pog.Connection,
  first: people.Provider,
  issuer: String,
  subject: String,
) -> people.Provider {
  let partner =
    people.custom_provider(
      issuer:,
      fresh_seconds: 300,
      grant_secret: "a secret of the tests",
      sign_in_url: fn(attempt) { Ok(page <> people.attempt_state(attempt)) },
      grant_url: fn(attempt, _) { Ok(page <> people.attempt_state(attempt)) },
      // Only a code of this provider is worth something here.
      exchange: fn(code, _) {
        let word =
          people.Confirmed(subject:, name: "Pat", refresh_token: Some("r"))
        case code {
          "partner" -> Ok(word)
          // An administrator turns the provider off while it answers.
          "late" -> {
            let assert Ok(_) =
              pog.query("update people.sign_in_provider set enabled = false")
              |> pog.execute(database)
            let assert Ok(Nil) = sign_in_providers.sign_out(database, issuer)
            Ok(word)
          }
          _ -> Error(people.ProviderRefused("a code of somebody else"))
        }
      },
      refresh: fn(_, _) { Error(people.TryAgain("away")) },
    )
  use asked <- sign_in_providers.with_others(first)
  use stored <- result.map(sign_in_providers.all(database))
  case list.any(stored, fn(one) { one.enabled && one.issuer == asked }) {
    True if asked == issuer -> Some(partner)
    True | False -> None
  }
}

/// What the form sends for this provider. `more` stands over it.
pub fn form(world: World, more: List(#(String, Json))) -> Json {
  [
    #("label", json.string("Partner company")),
    #("issuer", json.string(world.issuer)),
    #("client_id", json.string("hub-at-partner")),
    #("client_secret", json.string(client_secret)),
    #("scopes", json.string("email")),
    #("params", json.string("")),
    #("required_claim", json.string("")),
    #("admits_everybody", json.bool(False)),
    #("enabled", json.bool(True)),
    #("revision", json.null()),
  ]
  |> dict.from_list
  |> dict.merge(dict.from_list(more))
  |> dict.to_list
  |> json.object
}

pub fn send(
  world: World,
  browser: Browser,
  method: Method,
  path: String,
  body: Option(Json),
) -> #(Int, String) {
  let request =
    api_session_support.ask(browser, method, "/api/v1/" <> path)
    |> api_session_support.with_key(browser.form_key)
  let request = case body {
    Some(body) -> simulate.json_body(request, body)
    None -> request
  }
  let answer = router.handle(request, world.context)
  #(answer.status, simulate.read_body(answer))
}

/// The browser leaves for the second provider. Gives its cookie and the state.
pub fn leaves(world: World) -> #(String, String) {
  simulate.request(Get, "/login/company?to=app&provider=" <> world.name)
  |> router.handle(world.context)
  |> left
}

/// The same for a background grant, from the browser with this session.
pub fn leaves_for_grant(world: World, session: String) -> #(String, String) {
  simulate.request(Get, "/login/background")
  |> simulate.header("cookie", session)
  |> router.handle(world.context)
  |> left
}

fn left(begun: Response) -> #(String, String) {
  let assert Ok(address) = response.get_header(begun, "location")
  let assert Ok(#("", state)) = string.split_once(address, page) as address
  #(log.cookie(begun), state)
}

pub fn comes_back(
  world: World,
  cookie: String,
  state: String,
  query: String,
) -> Response {
  simulate.request(Get, "/auth/callback?state=" <> state <> query)
  |> simulate.header("cookie", cookie)
  |> router.handle(world.context)
}

pub fn signs_in(world: World) -> Response {
  let #(cookie, state) = leaves(world)
  comes_back(world, cookie, state, "&code=partner")
}

pub fn status_of(world: World, session: String) -> Int {
  let me =
    simulate.request(Get, "/api/v1/me")
    |> simulate.header("cookie", session)
    |> router.handle(world.context)
  me.status
}

/// The person of the second provider.
pub fn partner_id(world: World) -> Option(String) {
  person_id(world.database, world.issuer, world.subject)
}

pub fn person_id(
  database: pog.Connection,
  issuer: String,
  subject: String,
) -> Option(String) {
  let assert Ok(found) =
    people.find_expected(database, issuer:, subjects: [subject])
  list.key_find(found, subject)
  |> option.from_result
  |> option.map(fn(person) { person.person_id })
}
