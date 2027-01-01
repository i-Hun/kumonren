//// A loopback OpenID Connect provider that signs each returned ID token.

import exception
import gleam/bit_array
import gleam/bytes_tree
import gleam/crypto
import gleam/erlang/atom
import gleam/erlang/process
import gleam/http.{Get, Post}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import gleam/uri
import hub/action_log_support as log
import hub/company
import hub/context.{type Context, Context}
import hub/router
import hub/support
import mist
import people
import pog
import wisp.{type Response}
import wisp/simulate

pub const email = "admin@example.com"

const secret = "stand-in-client-secret-for-hs256"

const client = "team-setup"

pub fn signed(address: String) -> List(#(String, Json)) {
  [#("email", json.string(address)), #("email_verified", json.bool(True))]
}

pub fn sign_in(
  context: Context,
  subject: String,
  claims: List(#(String, Json)),
  algorithm: String,
) -> Response {
  callback(context, subject, claims, algorithm) |> router.handle(context)
}

pub fn callback(
  context: Context,
  subject: String,
  claims: List(#(String, Json)),
  algorithm: String,
) -> wisp.Request {
  let begun = login(context, 40)
  let assert Ok(location) = response.get_header(begun, "location")
  let assert Ok(address) = uri.parse(location)
  let assert Some(query) = address.query
  let assert Ok(query) = uri.parse_query(query)
  let assert Ok(state) = list.key_find(query, "state")
  let assert Ok(nonce) = list.key_find(query, "nonce")
  let body =
    pack([
      #("sub", json.string(subject)),
      #("nonce", json.string(nonce)),
      ..claims
    ])
  simulate.request(
    Get,
    "/auth/callback?state=" <> state <> "&code=" <> algorithm <> "." <> body,
  )
  |> simulate.header("cookie", log.cookie(begun))
}

fn login(context: Context, retries: Int) -> Response {
  let response = router.handle(simulate.request(Get, "/login/company"), context)
  let ready =
    response.get_header(response, "location")
    |> result.map(string.starts_with(_, "http://"))
  case ready, retries {
    Ok(True), _ | _, 0 -> response
    _, _ -> {
      process.sleep(25)
      login(context, retries - 1)
    }
  }
}

pub fn company_sign_in(
  database: pog.Connection,
  bootstrap: List(#(String, String)),
  run: fn(#(Context, people.Settings)) -> Nil,
) -> Nil {
  let port = process.new_subject()
  let assert Ok(server) =
    mist.new(provider_reply)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  use <- exception.defer(fn() { stop(server.pid) })
  let base = "http://127.0.0.1:" <> int.to_string(at)
  let values = [
    #("KUMONREN_OIDC_ISSUER", "https://login.example"),
    #("KUMONREN_OIDC_CLIENT_ID", client),
    #("KUMONREN_OIDC_CLIENT_SECRET", secret),
    #("KUMONREN_PUBLIC_URL", "https://hub.example"),
    #("KUMONREN_GRANT_SECRET", "abcdefghijklmnopqrstuvwxyz123456"),
    #("KUMONREN_ADMISSION", "approval"),
    ..bootstrap
  ]
  let assert Ok(Some(config)) =
    company.read(fn(name) { list.key_find(values, name) |> option.from_result })
  // The stand-in is reachable over the loopback interface without a TLS CA.
  let settings = people.Settings(..config.settings, issuer: base)
  let worker = people.supervised(settings)
  let assert Ok(oidc) = worker.start()
  use <- exception.defer(fn() { stop(oidc.pid) })
  run(#(
    Context(
      ..support.hub(database, None),
      company: Some(people.provider(settings)),
      door: config.door,
    ),
    settings,
  ))
}

fn stop(pid: process.Pid) -> Nil {
  let _ = process.monitor(pid)
  process.unlink(pid)
  process.send_abnormal_exit(pid, atom.create("shutdown"))
  let assert Ok(_) =
    process.new_selector()
    |> process.select_monitors(fn(down) { down })
    |> process.selector_receive(5000)
  Nil
}

fn provider_reply(
  incoming: request.Request(mist.Connection),
) -> response.Response(mist.ResponseData) {
  let base =
    "http://" <> result.unwrap(request.get_header(incoming, "host"), "no host")
  case incoming.method, request.path_segments(incoming) {
    Get, [".well-known", "openid-configuration"] ->
      json_reply(
        json.object([
          #("issuer", json.string(base)),
          #("authorization_endpoint", json.string(base <> "/authorize")),
          #("token_endpoint", json.string(base <> "/token")),
          #("jwks_uri", json.string(base <> "/keys")),
          #(
            "scopes_supported",
            json.array(["openid", "profile", "email"], json.string),
          ),
          #("response_types_supported", json.array(["code"], json.string)),
          #("subject_types_supported", json.array(["public"], json.string)),
          #(
            "id_token_signing_alg_values_supported",
            json.array(["HS256", "none"], json.string),
          ),
        ]),
      )
    Get, ["keys"] ->
      json_reply(json.object([#("keys", json.preprocessed_array([]))]))
    Post, ["token"] -> {
      let #(mode, fields) = posted_code(incoming)
      case int.parse(mode), mode {
        Ok(number), _ -> json_reply(refreshed(number, fields, base))
        _, "redirect" ->
          response.new(307)
          |> response.set_header("location", base <> "/redirected-token")
          |> response.set_body(mist.Bytes(bytes_tree.from_string("")))
        _, _ -> json_reply(token(mode, fields, base, refresh_token(1, fields)))
      }
    }
    Post, ["redirected-token"] -> {
      let #(_, fields) = posted_code(incoming)
      json_reply(token("HS256", fields, base, refresh_token(1, fields)))
    }
    _, _ ->
      response.new(404)
      |> response.set_body(mist.Bytes(bytes_tree.from_string("")))
  }
}

fn json_reply(body: Json) -> response.Response(mist.ResponseData) {
  response.new(200)
  |> response.set_header("content-type", "application/json")
  |> response.set_body(mist.Bytes(bytes_tree.from_string(json.to_string(body))))
}

/// Each answer brings a refresh token with the next number. The name of the
/// person tells which one the hub came with.
fn refreshed(number: Int, fields: String, base: String) -> Json {
  let name = json.string("Refresh " <> int.to_string(number))
  let named =
    string.drop_end(fields, 1) <> ",\"name\":" <> json.to_string(name) <> "}"
  token("HS256", named, base, refresh_token(number + 1, fields))
}

fn refresh_token(number: Int, fields: String) -> String {
  int.to_string(number) <> "." <> base64(fields)
}

/// The code of a sign-in, or the refresh token, which has a number in place of
/// the algorithm.
fn posted_code(
  incoming: request.Request(mist.Connection),
) -> #(String, String) {
  let assert Ok(read) = mist.read_body(incoming, 10_000)
  let assert Ok(text) = bit_array.to_string(read.body)
  let assert Ok(form) = uri.parse_query(text)
  let assert Ok(code) =
    list.key_find(form, "code")
    |> result.lazy_or(fn() { list.key_find(form, "refresh_token") })
  let assert Ok(#(mode, fields)) = string.split_once(code, ".")
  let assert Ok(fields) = bit_array.base64_url_decode(fields)
  let assert Ok(fields) = bit_array.to_string(fields)
  #(mode, fields)
}

fn token(
  algorithm: String,
  fields: String,
  base: String,
  refresh: String,
) -> Json {
  let without_opening_brace = string.drop_start(fields, 1)
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let standard =
    json.to_string(
      json.object([
        #("iss", json.string(base)),
        #("aud", json.string(client)),
        #("iat", json.int(now)),
        #("exp", json.int(now + 120)),
      ]),
    )
  let body = string.drop_end(standard, 1) <> "," <> without_opening_brace
  let header = case algorithm {
    "none" -> "none"
    _ -> "HS256"
  }
  let input = pack([#("alg", json.string(header))]) <> "." <> base64(body)
  let signature = case algorithm {
    "none" -> ""
    "forged" -> base64("not signed by the provider")
    _ ->
      crypto.hmac(
        bit_array.from_string(input),
        crypto.Sha256,
        bit_array.from_string(secret),
      )
      |> bit_array.base64_url_encode(False)
  }
  json.object([
    #("id_token", json.string(input <> "." <> signature)),
    #("access_token", json.string("unused")),
    #("token_type", json.string("Bearer")),
    #("refresh_token", json.string(refresh)),
    // The response body is not a substitute for claims inside the ID token.
    ..signed(email)
  ])
}

fn pack(fields: List(#(String, Json))) -> String {
  json.object(fields) |> json.to_string |> base64
}

fn base64(text: String) -> String {
  text |> bit_array.from_string |> bit_array.base64_url_encode(False)
}
