//// The verify slice with a fixed clock, a fixed key and crafted tokens.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import identity
import identity/fixtures
import identity/jwt

fn forged(token: String) -> Nil {
  assert fixtures.verify(token, 1000, "turn-1") == Error(identity.Forged)
}

fn payload_json(
  grant: identity.Grant,
  expires_at: Int,
  audience: String,
) -> String {
  json.object([
    #("iss", json.string("kumonren")),
    #("aud", json.string(audience)),
    #("turn", json.string(grant.turn_id)),
    #("session", json.string(grant.session_id)),
    #("claim", json.int(grant.claim_number)),
    #("agent", json.string(grant.agent)),
    #("model", json.string(grant.model)),
    #("tools", json.array(grant.tools, json.string)),
    #("exp", json.int(expires_at)),
  ])
  |> json.to_string
}

/// Signed with the right key, whatever the claims say.
fn signed(claims: String) -> String {
  let assert Ok(key) = jwt.key(fixtures.secret)
  let assert Ok(token) = jwt.sign(key, claims)
  token
}

fn encoded(text: String) -> String {
  bit_array.base64_url_encode(bit_array.from_string(text), False)
}

fn change(character: String) -> String {
  case character {
    "A" -> "B"
    _ -> "A"
  }
}

fn replaced(text: String, index: Int) -> String {
  text
  |> string.to_graphemes
  |> list.index_map(fn(character, position) {
    case position == index {
      True -> change(character)
      False -> character
    }
  })
  |> string.concat
}

type NoSignature {
  NoSignature
}

fn signature_bytes(token: String) -> Result(BitArray, NoSignature) {
  case string.split(token, on: ".") {
    [_, _, signature] ->
      bit_array.base64_url_decode(signature)
      |> result.replace_error(NoSignature)
    _ -> Error(NoSignature)
  }
}

pub fn grant_survives_a_token_test() -> Nil {
  let token = fixtures.issued()
  assert fixtures.verify(token, 1000, "turn-1") == Ok(fixtures.grant())
}

pub fn another_turn_is_named_test() -> Nil {
  let token = fixtures.issued()
  assert fixtures.verify(token, 1000, "turn-2") == Error(identity.OtherTurn)
}

pub fn another_key_is_forged_test() -> Nil {
  let token = fixtures.issued()
  assert identity.verify_turn_token(
      fixtures.other_key(),
      fixtures.clock(1000),
      token:,
      turn_id: "turn-1",
    )
    == Error(identity.Forged)
}

pub fn expiry_is_exact_test() -> Nil {
  let token =
    fixtures.issue_at(now: 1000, grant: fixtures.grant(), lifetime_seconds: 60)
  assert fixtures.verify(token, 1059, "turn-1") == Ok(fixtures.grant())
  assert fixtures.verify(token, 1060, "turn-1") == Error(identity.Expired)
  assert fixtures.verify(token, 1061, "turn-1") == Error(identity.Expired)
  assert fixtures.verify(token, 2000, "turn-1") == Error(identity.Expired)
  let longer =
    fixtures.issue_at(now: 1000, grant: fixtures.grant(), lifetime_seconds: 900)
  assert fixtures.verify(longer, 1899, "turn-1") == Ok(fixtures.grant())
  assert fixtures.verify(longer, 1900, "turn-1") == Error(identity.Expired)
}

pub fn every_changed_character_is_refused_test() -> Nil {
  let token = fixtures.issued()
  let assert [header, payload, signature] = string.split(token, on: ".")
  let assert Ok(original_signature) = bit_array.base64_url_decode(signature)
  let header_end = string.length(header)
  let payload_end = header_end + 1 + string.length(payload)
  string.to_graphemes(token)
  |> list.index_map(fn(_, index) { index })
  |> list.each(fn(index) {
    let changed = replaced(token, index)
    let result = fixtures.verify(changed, 1000, "turn-1")
    let header_or_payload =
      index <= header_end || index >= header_end + 1 && index <= payload_end
    case header_or_payload {
      True -> {
        assert result == Error(identity.Forged)
      }
      False ->
        case signature_bytes(changed) {
          Ok(bytes) if bytes == original_signature -> {
            assert result == Ok(fixtures.grant())
          }
          _ -> {
            assert result == Error(identity.Forged)
          }
        }
    }
  })
}

pub fn wider_tools_glued_to_old_signature_are_forged_test() -> Nil {
  let token = fixtures.issued()
  let assert [header, _, signature] = string.split(token, on: ".")
  let wider =
    identity.Grant(..fixtures.grant(), tools: ["atlas.read", "atlas.write"])
  let payload = payload_json(wider, 1060, "kumonren.turn") |> encoded
  forged(string.concat([header, ".", payload, ".", signature]))
}

pub fn signed_without_issuer_and_audience_is_forged_test() -> Nil {
  let json =
    json.object([
      #("turn", json.string("turn-1")),
      #("session", json.string("session-1")),
      #("claim", json.int(3)),
      #("agent", json.string("agent-1")),
      #("model", json.string("model-1")),
      #("tools", json.array(["atlas.read"], json.string)),
      #("exp", json.int(1100)),
    ])
    |> json.to_string
  forged(signed(json))
}

pub fn signed_for_another_audience_is_forged_test() -> Nil {
  let grant = fixtures.grant()
  forged(signed(payload_json(grant, 1100, "kumonren.session")))
}

pub fn signed_with_invalid_grant_is_forged_test() -> Nil {
  let grant = identity.Grant(..fixtures.grant(), agent: "")
  forged(signed(payload_json(grant, 1100, "kumonren.turn")))
  let grant =
    identity.Grant(..fixtures.grant(), tools: ["atlas.read", "atlas.read"])
  forged(signed(payload_json(grant, 1100, "kumonren.turn")))
  let grant = identity.Grant(..fixtures.grant(), claim_number: 0)
  forged(signed(payload_json(grant, 1100, "kumonren.turn")))
}

/// A token from before claims had numbers names no claim.
pub fn signed_without_a_claim_is_forged_test() -> Nil {
  let text = payload_json(fixtures.grant(), 1100, "kumonren.turn")
  let without = string.replace(text, "\"claim\":3,", "")
  assert without != text
  forged(signed(without))
}

pub fn signed_with_another_shape_is_forged_test() -> Nil {
  let json =
    json.object([
      #("iss", json.string("kumonren")),
      #("aud", json.string("kumonren.turn")),
      #("turn", json.string("turn-1")),
      #("exp", json.int(1100)),
    ])
    |> json.to_string
  forged(signed(json))
}

/// The public key is known to everyone, so nothing made from it may pass.
pub fn a_header_cannot_choose_the_algorithm_test() -> Nil {
  let assert [_, claims, signature] = string.split(fixtures.issued(), on: ".")
  let assert Ok(x) =
    json.parse(
      identity.public_keys(fixtures.key()),
      decode.at(["keys"], decode.list(decode.at(["x"], decode.string))),
    )
    |> result.try(fn(keys) {
      list.first(keys) |> result.replace_error(json.UnexpectedEndOfInput)
    })
  let assert Ok(public) = bit_array.base64_url_decode(x)
  let hmac = fn(header, secret) {
    let text = encoded(header) <> "." <> claims
    let mac = crypto.hmac(<<text:utf8>>, crypto.Sha256, secret)
    text <> "." <> bit_array.base64_url_encode(mac, False)
  }
  let hs256 = "{\"alg\":\"HS256\",\"typ\":\"JWT\"}"
  forged(hmac(hs256, public))
  forged(hmac(hs256, <<x:utf8>>))
  forged(hmac(hs256, <<fixtures.secret:utf8>>))
  let none = encoded("{\"alg\":\"none\"}")
  forged(none <> "." <> claims <> ".")
  forged(none <> "." <> claims <> "." <> signature)
}

/// The format before key pairs.
pub fn a_token_of_the_shared_secret_is_forged_test() -> Nil {
  let text = payload_json(fixtures.grant(), 1100, "kumonren.turn")
  forged(crypto.sign_message(
    <<text:utf8>>,
    <<fixtures.secret:utf8>>,
    crypto.Sha256,
  ))
}

pub fn garbage_tokens_are_forged_test() -> Nil {
  forged("")
  forged("..")
  forged("a.b.c")
  forged("токен")
  let assert [header, claims, _] = string.split(fixtures.issued(), on: ".")
  forged(header <> "." <> claims <> ".")
  forged(header <> "." <> claims <> ".AAAA")
  forged(header <> "." <> claims)
  forged(string.repeat("A", 8193))
  forged(fixtures.issued() <> string.repeat("A", 8193))
}

pub fn token_over_the_limit_is_forged_before_crypto_test() -> Nil {
  // Correctly signed and valid JSON, so only the length limit can refuse it.
  let text = payload_json(fixtures.grant(), 1100, "kumonren.turn")
  let accepted = signed(text <> string.repeat(" ", 100))
  assert fixtures.verify(accepted, 1000, "turn-1") == Ok(fixtures.grant())
  forged(signed(text <> string.repeat(" ", 7000)))
}

pub fn tampered_payload_is_forged_test() -> Nil {
  let token = fixtures.issued()
  let assert [header, payload, signature] = string.split(token, on: ".")
  let last =
    string.to_graphemes(payload)
    |> list.last
    |> result.unwrap("A")
  let payload = string.drop_end(payload, 1) <> change(last)
  forged(string.concat([header, ".", payload, ".", signature]))
}

pub fn allows_tool_is_exact_test() -> Nil {
  let grant = fixtures.grant()
  assert identity.allows_tool(grant, "atlas.read")
  assert !identity.allows_tool(grant, "atlas.write")
  assert !identity.allows_tool(grant, "atlas.read2")
  assert !identity.allows_tool(grant, "Atlas.read")
}

pub fn allows_model_is_exact_test() -> Nil {
  let grant = fixtures.grant()
  assert identity.allows_model(grant, "model-1")
  assert !identity.allows_model(grant, "model-2")
  assert !identity.allows_model(grant, "Model-1")
}

pub fn empty_tools_grant_allows_no_tool_test() -> Nil {
  let grant = identity.Grant(..fixtures.grant(), tools: [])
  let token = fixtures.issue_at(now: 1000, grant:, lifetime_seconds: 60)
  let assert Ok(verified) = fixtures.verify(token, 1000, "turn-1")
  assert verified.tools == []
  assert !identity.allows_tool(verified, "atlas.read")
}

pub fn a_token_without_an_expected_turn_proves_the_same_test() -> Nil {
  let read = fn(token, now) {
    identity.read_turn_token(fixtures.key(), fixtures.clock(now), token:)
  }
  let token = fixtures.issued()
  assert read(token, 1000) == Ok(fixtures.grant())
  assert read(token, 1060) == Error(identity.Expired)
  assert read(token <> "A", 1000) == Error(identity.Forged)
  assert read("", 1000) == Error(identity.Forged)
}
