import airflow_mcp/airflow
import airflow_mcp/router.{type Context, Context}
import airflow_mcp/support
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string

fn dags(_method: String, _url: String) -> #(Int, String) {
  #(200, "{\"dags\":[],\"total_entries\":0}")
}

fn server() -> Context {
  support.context(airflow.Two, process.new_subject(), dags)
}

fn code(context: Context) -> String {
  let #(address, query) =
    support.authorize(context, Some("other=1; session=ada"), [])
    |> support.leads
  assert address == support.hub
  assert list.key_find(query, "state") == Ok("s1")
  let assert Ok(code) = list.key_find(query, "code")
  code
}

fn field(answer: #(Int, String), name: String) -> String {
  assert answer.0 == 200
  let assert Ok(value) = json.parse(answer.1, decode.at([name], decode.string))
  value
}

pub fn a_person_in_airflow_gets_a_key_that_works_test() -> Nil {
  let asked = process.new_subject()
  let context = support.context(airflow.Two, asked, dags)
  let answer = support.exchange(context, code(context))
  let key = field(answer, "access_token")
  let assert #(200, body) =
    support.mcp(context, Some(key), "tools/call", [
      #("name", json.string("list_dags")),
      #("arguments", json.object([])),
    ])
  assert string.contains(body, "\"isError\":false")
  // Only the session went to Airflow, no other cookie of the browser.
  let assert Ok(support.Asked(cookie: "session=ada", ..)) =
    process.receive(asked, 0)
  // Nothing that the hub keeps shows the session.
  assert !string.contains(answer.1, "ada")
  Nil
}

pub fn a_stranger_signs_in_at_airflow_first_test() -> Nil {
  let context = server()
  let response = support.authorize(context, None, [])
  let #(login, query) = support.leads(response)
  assert login == "/login/keycloak"
  let assert Ok(next) = list.key_find(query, "next")
  assert string.starts_with(next, "/kumoren/authorize?signed_in=yes&")
  assert string.contains(next, "state=s1")
  // Who comes back without a session does not go round for ever.
  let back = support.authorize(context, None, [#("signed_in", "yes")])
  assert support.leads(back)
    == #(support.hub, [#("error", "access_denied"), #("state", "s1")])
}

pub fn a_path_of_airflow_stays_in_front_test() -> Nil {
  let context = Context(..server(), base_path: "/data/airflow")
  assert support.authorize(context, None, []).status == 404
}

pub fn a_code_goes_only_to_the_hub_test() -> Nil {
  let status = fn(name, value) {
    support.authorize(server(), Some("session=ada"), [#(name, value)]).status
  }
  assert status("redirect_uri", support.hub) == 303
  assert status("redirect_uri", "https://hub.test.evil/connections/callback/a")
    == 400
  assert status("redirect_uri", "https://hub.test/elsewhere") == 400
  assert status("redirect_uri", support.hub <> "?to=evil") == 400
  assert status("redirect_uri", support.hub <> "/../../elsewhere") == 400
  assert status("client_id", "another") == 400
  assert status("code_challenge_method", "plain") == 400
  assert status("code_challenge", "short") == 400
  assert status("response_type", "token") == 400
}

pub fn a_code_opens_only_for_the_hub_that_asked_and_soon_test() -> Nil {
  let context = server()
  let code = code(context)
  let ask = fn(context, name, value) {
    support.token(
      context,
      [
        #("grant_type", "authorization_code"),
        #("code", code),
        #("redirect_uri", support.hub),
        #("code_verifier", support.verifier),
      ]
        |> list.key_set(name, value),
    )
  }
  let refused = #(400, "{\"error\":\"invalid_grant\"}")
  assert ask(context, "code_verifier", "another") == refused
  assert ask(context, "redirect_uri", support.hub <> "-b") == refused
  assert ask(context, "code", "nonsense") == refused
  assert ask(Context(..context, now: fn() { 1060 }), "code", code) == refused
  assert ask(context, "grant_type", "password")
    == #(400, "{\"error\":\"unsupported_grant_type\"}")
  assert ask(Context(..context, now: fn() { 1059 }), "code", code).0 == 200
}

pub fn a_key_is_renewed_while_airflow_knows_the_session_test() -> Nil {
  let context = server()
  let answer = support.exchange(context, code(context))
  let renew = fn(context, key) {
    support.token(context, [
      #("grant_type", "refresh_token"),
      #("refresh_token", key),
    ])
  }
  let refresh = field(answer, "refresh_token")
  assert renew(context, refresh).0 == 200
  // The key for calls does not renew itself.
  assert renew(context, field(answer, "access_token")).0 == 400
  let gone = Context(..context, send: fn(_, _, _, _) { Ok(#(403, [], <<>>)) })
  assert renew(gone, refresh) == #(400, "{\"error\":\"invalid_grant\"}")
  // Airflow that is down ends no session.
  let down = Context(..context, send: fn(_, _, _, _) { Ok(#(502, [], <<>>)) })
  assert renew(down, refresh).0 == 503
}

pub fn a_call_needs_a_key_of_now_test() -> Nil {
  let context = server()
  let answer = support.exchange(context, code(context))
  let call = fn(context, key) {
    support.mcp(context, key, "tools/call", [
      #("name", json.string("list_dags")),
    ]).0
  }
  let key = field(answer, "access_token")
  assert call(context, Some(key)) == 200
  assert call(context, None) == 401
  assert call(context, Some("nonsense")) == 401
  assert call(context, Some(field(answer, "refresh_token"))) == 401
  assert call(Context(..context, now: fn() { 9000 }), Some(key)) == 401
}

pub fn the_agent_hears_that_the_person_signed_out_test() -> Nil {
  let context = server()
  let key = field(support.exchange(context, code(context)), "access_token")
  use status <- list.each([401, 403])
  let gone =
    Context(..context, send: fn(_, _, _, _) { Ok(#(status, [], <<>>)) })
  let assert #(200, body) =
    support.mcp(gone, Some(key), "tools/call", [
      #("name", json.string("list_dags")),
    ])
  assert string.contains(body, "the person has signed out of Airflow")
  assert string.contains(body, "\"isError\":true")
}

pub fn a_page_that_took_the_token_away_is_no_obstacle_test() -> Nil {
  let knows = fn(_, url, headers, _) {
    let has_token = list.key_find(headers, "authorization") == Ok("Bearer t2")
    case string.ends_with(url, "/auth/"), has_token {
      True, _ -> Ok(#(302, [#("set-cookie", "_token=t2; Path=/")], <<>>))
      False, True -> Ok(#(200, [], <<"{}":utf8>>))
      False, False -> Ok(#(401, [], <<>>))
    }
  }
  let context =
    support.context(airflow.Three, process.new_subject(), dags)
    |> fn(context) { Context(..context, send: knows) }
  assert support.authorize(context, Some("session=ada"), [])
    |> support.leads
    |> fn(leads) { leads.0 }
    == support.hub
}
