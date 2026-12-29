//// A stand-in of Microsoft on this computer for the bot of Teams: the keys that
//// the Bot Connector signs with, tokens for the application and the server that
//// takes its messages. It signs with keys that are no secret, made of two
//// Mersenne primes each.

import gleam/bit_array
import gleam/bytes_tree
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/result
import gleam/string
import mist

pub const app_id = "0a1b2c3d-0000-4000-8000-0a1b2c3d4e5f"

pub const password = "stand~in+secret"

pub const tenant = "11111111-2222-4333-8444-555555555555"

pub const issuer = "https://api.botframework.com"

const bearer = "stand-in-token"

/// What the stand-in got.
pub type Seen {
  /// A look at the keys, or at the document that names them.
  AskedKeys(path: String)
  AskedToken(tenant: String, form: String)
  /// A message of the bot: the conversation and the body.
  Posted(conversation: String, body: String)
  /// Anything else, or a call without the token of the application.
  Refused(method: String, path: String)
}

pub type Stand {
  Stand(url: String, seen: Subject(Seen))
}

pub fn run(test_case: fn(Stand) -> Nil) -> Nil {
  let seen = process.new_subject()
  let port = process.new_subject()
  let handler = fn(incoming: Request(mist.Connection)) {
    answer(incoming, seen)
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  test_case(Stand("http://127.0.0.1:" <> int.to_string(at), seen))
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, "done")
}

/// A key pair of RSA.
pub type Key {
  Key(id: String, modulus: Int, private: Int, bytes: Int)
}

const exponent = 65_537

/// The key that stands for Teams.
pub fn teams_key() -> Key {
  key("teams-1", 521, 607)
}

/// A key of Microsoft that does not stand for Teams.
pub fn other_key() -> Key {
  key("other-1", 607, 1279)
}

/// A key that signs as `teams_key` and is not it.
pub fn forged_key() -> Key {
  Key(..key("teams-1", 127, 1279), id: "teams-1")
}

fn key(id: String, first: Int, second: Int) -> Key {
  let p = int.bitwise_shift_left(1, first) - 1
  let q = int.bitwise_shift_left(1, second) - 1
  Key(
    id:,
    modulus: p * q,
    private: inverse(exponent, { p - 1 } * { q - 1 }),
    bytes: { first + second + 7 } / 8,
  )
}

/// A token as the Bot Connector writes it.
pub fn token(
  key: Key,
  algorithm: String,
  claims: List(#(String, Json)),
) -> String {
  let part = fn(value) {
    json.to_string(json.object(value))
    |> bit_array.from_string
    |> bit_array.base64_url_encode(False)
  }
  let head =
    part([
      #("alg", json.string(algorithm)),
      #("typ", json.string("JWT")),
      #("kid", json.string(key.id)),
    ])
  let signed = head <> "." <> part(claims)
  signed <> "." <> bit_array.base64_url_encode(sign(key, signed), False)
}

/// `RSASSA-PKCS1-v1_5` with SHA-256, as RFC 8017 writes it.
fn sign(key: Key, text: String) -> BitArray {
  let digest = crypto.hash(crypto.Sha256, bit_array.from_string(text))
  let info = <<
    0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04,
    0x02, 0x01, 0x05, 0x00, 0x04, 0x20, digest:bits,
  >>
  let padding = key.bytes - bit_array.byte_size(info) - 3
  let block =
    bit_array.concat([
      <<0, 1>>,
      bit_array.concat(list.repeat(<<0xff>>, padding)),
      <<0>>,
      info,
    ])
  write(power(read(block), key.private, key.modulus), key.bytes)
}

fn read(bytes: BitArray) -> Int {
  case bytes {
    <<first, rest:bits>> ->
      first
      * int.bitwise_shift_left(1, 8 * bit_array.byte_size(rest))
      + read(rest)
    _ -> 0
  }
}

fn write(number: Int, bytes: Int) -> BitArray {
  <<number:size({ bytes * 8 })>>
}

fn power(base: Int, exp: Int, modulus: Int) -> Int {
  case exp {
    0 -> 1
    _ -> {
      let half = power(base * base % modulus, exp / 2, modulus)
      case exp % 2 {
        0 -> half
        _ -> base * half % modulus
      }
    }
  }
}

/// The inverse of `a` modulo `m`, which has one.
fn inverse(a: Int, m: Int) -> Int {
  let x = euclid(a, m, 1, 0)
  { x % m + m } % m
}

fn euclid(a: Int, b: Int, x: Int, next: Int) -> Int {
  case b {
    0 -> x
    _ -> euclid(b, a % b, next, x - a / b * next)
  }
}

fn jwk(key: Key, endorsements: List(String)) -> Json {
  let number = fn(value, bytes) {
    json.string(bit_array.base64_url_encode(write(value, bytes), False))
  }
  json.object([
    #("kty", json.string("RSA")),
    #("use", json.string("sig")),
    #("kid", json.string(key.id)),
    #("n", number(key.modulus, key.bytes)),
    #("e", number(exponent, 3)),
    #("endorsements", json.array(endorsements, json.string)),
  ])
}

fn answer(
  incoming: Request(mist.Connection),
  seen: Subject(Seen),
) -> Response(mist.ResponseData) {
  let body = case mist.read_body(incoming, 100_000) {
    Ok(read) -> bit_array.to_string(read.body) |> result.unwrap("")
    Error(_) -> ""
  }
  let base =
    "http://" <> result.unwrap(request.get_header(incoming, "host"), "no host")
  let as_bot =
    request.get_header(incoming, "authorization") == Ok("Bearer " <> bearer)
  case incoming.method, request.path_segments(incoming) {
    http.Get, ["openid"] -> {
      process.send(seen, AskedKeys(incoming.path))
      reply(
        200,
        json.to_string(
          json.object([#("jwks_uri", json.string(base <> "/keys"))]),
        ),
      )
    }
    http.Get, ["keys"] -> {
      process.send(seen, AskedKeys(incoming.path))
      let keys = [
        jwk(teams_key(), ["msteams"]),
        jwk(other_key(), ["skype"]),
      ]
      reply(
        200,
        json.to_string(json.object([#("keys", json.preprocessed_array(keys))])),
      )
    }
    http.Post, [of, "oauth2", "v2.0", "token"] -> {
      process.send(seen, AskedToken(of, body))
      reply(200, "{\"access_token\":\"" <> bearer <> "\",\"expires_in\":3600}")
    }
    http.Post, ["v3", "conversations", conversation, "activities"] if as_bot -> {
      process.send(seen, Posted(conversation, body))
      reply(201, "{\"id\":\"1\"}")
    }
    method, _ -> {
      process.send(
        seen,
        Refused(string.uppercase(http.method_to_string(method)), incoming.path),
      )
      reply(401, "{}")
    }
  }
}

fn reply(status: Int, body: String) -> Response(mist.ResponseData) {
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
}
