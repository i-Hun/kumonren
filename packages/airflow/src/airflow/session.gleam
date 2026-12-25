//// The session of a person in Airflow: the cookies that Airflow gave to their
//// browser. They are sealed, and the hub keeps only the result, as the key of the
//// person.

import ffi
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Cookies =
  List(#(String, String))

/// `session` in Airflow 2. In Airflow 3 `_token`, and with the auth manager for
/// Keycloak the other two. No other cookie of the browser is looked at.
const names = ["session", "_token", "_access_token", "_refresh_token"]

pub fn pick(cookies: Cookies) -> Cookies {
  use name <- list.filter_map(names)
  use value <- result.map(list.key_find(cookies, name))
  #(name, value)
}

/// What Airflow set in an answer takes the place of what was there.
pub fn renewed(cookies: Cookies, headers: List(#(String, String))) -> Cookies {
  let set = {
    use #(name, value) <- list.filter_map(headers)
    case string.lowercase(name) {
      "set-cookie" ->
        string.split_once(value, ";")
        |> result.map(fn(parts) { parts.0 })
        |> result.unwrap(value)
        |> string.split_once("=")
      _ -> Error(Nil)
    }
  }
  pick(list.append(list.reverse(set), cookies))
  |> list.filter(fn(cookie) { cookie.1 != "" })
}

/// Whether Airflow 3 makes `_token` from a session of its pages. The auth manager
/// for Keycloak has none.
pub fn gives_tokens(cookies: Cookies) -> Bool {
  let has = fn(name) { result.is_ok(list.key_find(cookies, name)) }
  has("session") && !has("_access_token")
}

pub fn without_token(cookies: Cookies) -> Cookies {
  list.filter(cookies, fn(cookie) { cookie.0 != "_token" })
}

/// How long a key made of these cookies may do without the next one. Keycloak
/// ends a `_refresh_token` that nobody used for half an hour, unless told else.
pub fn seconds(cookies: Cookies) -> Int {
  case list.key_find(cookies, "_refresh_token") {
    Ok(_) -> 600
    Error(Nil) -> 3600
  }
}

/// Airflow 3.0 reads `_token` only from the second header. The auth manager for
/// Keycloak needs all its cookies, and the header would hide them.
pub fn headers(cookies: Cookies) -> List(#(String, String)) {
  let pairs = list.map(cookies, fn(cookie) { cookie.0 <> "=" <> cookie.1 })
  let found = list.key_find(cookies, _)
  let bearer = case found("_token"), found("_access_token") {
    Ok(token), Error(Nil) -> [#("authorization", "Bearer " <> token)]
    _, _ -> []
  }
  [#("cookie", string.join(pairs, "; ")), ..bearer]
}

/// Holds the key as a function, so that nothing prints it by accident.
pub opaque type Sealer {
  Sealer(key: fn() -> BitArray)
}

/// What one sealed for the server `name` opens for no other.
pub fn sealer(secret: String, name: String) -> Sealer {
  let use_for = <<"kumonren.airflow\n":utf8, name:utf8>>
  let key = crypto.hmac(use_for, crypto.Sha256, <<secret:utf8>>)
  Sealer(fn() { key })
}

/// What a sealed session is for. One does not open as another.
pub type Purpose {
  /// The hub exchanges it once, soon, for the two others. Only whoever knows the
  /// secret behind `challenge` can (PKCE).
  Code(return_to: String, challenge: String)
  Access
  Refresh
}

fn about(purpose: Purpose) -> BitArray {
  case purpose {
    Code(return_to:, challenge:) -> <<
      "code\n":utf8,
      challenge:utf8,
      "\n":utf8,
      return_to:utf8,
    >>
    Access -> <<"access":utf8>>
    Refresh -> <<"refresh":utf8>>
  }
}

pub fn seal(
  sealer: Sealer,
  purpose: Purpose,
  cookies: Cookies,
  until until: Int,
) -> Option(String) {
  let pair = fn(cookie: #(String, String)) {
    json.array([cookie.0, cookie.1], json.string)
  }
  let text =
    json.object([
      #("until", json.int(until)),
      #("cookies", json.array(cookies, pair)),
    ])
    |> json.to_string
  ffi.aes_seal(<<text:utf8>>, sealer.key(), about(purpose))
  |> option.from_result
  |> option.map(bit_array.base64_url_encode(_, False))
}

/// The cookies, or none when the text is sealed otherwise or too old.
pub fn open(
  sealer: Sealer,
  purpose: Purpose,
  sealed: String,
  now now: Int,
) -> Option(Cookies) {
  use bytes <- option.then(
    bit_array.base64_url_decode(sealed) |> option.from_result,
  )
  use text <- option.then(
    ffi.aes_open(bytes, sealer.key(), about(purpose)) |> option.from_result,
  )
  case json.parse_bits(text, decoder()) {
    Ok(#(until, cookies)) if until > now -> Some(cookies)
    Ok(#(_, _)) | Error(_) -> None
  }
}

fn decoder() -> Decoder(#(Int, Cookies)) {
  let pair = {
    use name <- decode.field(0, decode.string)
    use value <- decode.field(1, decode.string)
    decode.success(#(name, value))
  }
  use until <- decode.field("until", decode.int)
  use cookies <- decode.field("cookies", decode.list(pair))
  decode.success(#(until, cookies))
}
