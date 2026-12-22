//// The verify slice with a fixed clock, a fixed key and crafted tokens.

import gleam/bit_array
import gleam/crypto
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import identity
import identity/fixtures

fn forged(token: String) -> Nil {
  assert fixtures.verify(token, 1000, "turn-1") == Error(identity.Forged)
}

fn payload_json(
  grant: identity.Grant,
  expires_at: Int,
  use_mark: String,
) -> String {
  json.object([
    #("use", json.string(use_mark)),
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

fn signed(text: String, algorithm: crypto.HashAlgorithm) -> String {
  crypto.sign_message(
    bit_array.from_string(text),
    bit_array.from_string(fixtures.secret),
    algorithm,
  )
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

fn signature_bytes(token: String) -> Result(BitArray, Nil) {
  case string.split(token, on: ".") {
    [_, _, signature] -> bit_array.base64_url_decode(signature)
    _ -> Error(Nil)
  }
}

pub fn grant_survives_a_token_test() {
  let token = fixtures.issued()
  assert fixtures.verify(token, 1000, "turn-1") == Ok(fixtures.grant())
}

pub fn another_turn_is_named_test() {
  let token = fixtures.issued()
  assert fixtures.verify(token, 1000, "turn-2") == Error(identity.OtherTurn)
}

pub fn another_key_is_forged_test() {
  let token = fixtures.issued()
  assert identity.verify_turn_token(
      fixtures.other_key(),
      fixtures.clock(1000),
      token:,
      turn_id: "turn-1",
    )
    == Error(identity.Forged)
}

pub fn expiry_is_exact_test() {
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

pub fn every_changed_character_is_refused_test() {
  let token = fixtures.issued()
  let assert [header, payload, signature] = string.split(token, on: ".")
  let assert Ok(original_signature) = bit_array.base64_url_decode(signature)
  let header_end = string.length(header)
  let payload_end = header_end + 1 + string.length(payload)
  string.to_graphemes(token)
  |> list.index_map(fn(_, index) {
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

pub fn wider_tools_glued_to_old_signature_are_forged_test() {
  let token = fixtures.issued()
  let assert [header, _, signature] = string.split(token, on: ".")
  let wider =
    identity.Grant(..fixtures.grant(), tools: ["atlas.read", "atlas.write"])
  let payload = payload_json(wider, 1060, "kumoren.turn.v1") |> encoded
  forged(string.concat([header, ".", payload, ".", signature]))
}

pub fn signed_without_use_is_forged_test() {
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
  forged(signed(json, crypto.Sha256))
}

pub fn signed_with_another_use_is_forged_test() {
  let grant = fixtures.grant()
  forged(signed(payload_json(grant, 1100, "kumoren.session.v1"), crypto.Sha256))
}

pub fn signed_with_invalid_grant_is_forged_test() {
  let grant = identity.Grant(..fixtures.grant(), agent: "")
  forged(signed(payload_json(grant, 1100, "kumoren.turn.v1"), crypto.Sha256))
  let grant =
    identity.Grant(..fixtures.grant(), tools: ["atlas.read", "atlas.read"])
  forged(signed(payload_json(grant, 1100, "kumoren.turn.v1"), crypto.Sha256))
  let grant = identity.Grant(..fixtures.grant(), claim_number: 0)
  forged(signed(payload_json(grant, 1100, "kumoren.turn.v1"), crypto.Sha256))
}

/// A token from before claims had numbers names no claim.
pub fn signed_without_a_claim_is_forged_test() {
  let text = payload_json(fixtures.grant(), 1100, "kumoren.turn.v1")
  let without = string.replace(text, "\"claim\":3,", "")
  assert without != text
  forged(signed(without, crypto.Sha256))
}

pub fn signed_with_another_shape_is_forged_test() {
  let json =
    json.object([
      #("use", json.string("kumoren.turn.v1")),
      #("turn", json.string("turn-1")),
      #("exp", json.int(1100)),
    ])
    |> json.to_string
  forged(signed(json, crypto.Sha256))
}

pub fn signed_with_sha512_is_forged_test() {
  let grant = fixtures.grant()
  forged(signed(payload_json(grant, 1100, "kumoren.turn.v1"), crypto.Sha512))
}

pub fn signed_with_another_header_is_forged_test() {
  let grant = fixtures.grant()
  let payload = payload_json(grant, 1100, "kumoren.turn.v1") |> encoded
  let header = bit_array.base64_url_encode(<<"HS384":utf8>>, False)
  let signature =
    crypto.hmac(
      bit_array.from_string(header <> "." <> payload),
      crypto.Sha384,
      bit_array.from_string(fixtures.secret),
    )
    |> bit_array.base64_url_encode(False)
  forged(string.concat([header, ".", payload, ".", signature]))
}

pub fn garbage_tokens_are_forged_test() {
  forged("")
  forged("..")
  forged("a.b.c")
  forged("токен")
  forged(string.repeat("A", 8193))
  forged(fixtures.issued() <> string.repeat("A", 8193))
}

pub fn token_over_the_limit_is_forged_before_crypto_test() {
  // Correctly signed and valid JSON, so only the length limit can refuse it.
  let text = payload_json(fixtures.grant(), 1100, "kumoren.turn.v1")
  let accepted = signed(text <> string.repeat(" ", 100), crypto.Sha256)
  assert fixtures.verify(accepted, 1000, "turn-1") == Ok(fixtures.grant())
  forged(signed(text <> string.repeat(" ", 7000), crypto.Sha256))
}

pub fn tampered_payload_is_forged_test() {
  let token = fixtures.issued()
  let assert [header, payload, signature] = string.split(token, on: ".")
  let last =
    string.to_graphemes(payload)
    |> list.last
    |> result.unwrap("A")
  let payload = string.drop_end(payload, 1) <> change(last)
  forged(string.concat([header, ".", payload, ".", signature]))
}

pub fn allows_tool_is_exact_test() {
  let grant = fixtures.grant()
  assert identity.allows_tool(grant, "atlas.read")
  assert !identity.allows_tool(grant, "atlas.write")
  assert !identity.allows_tool(grant, "atlas.read2")
  assert !identity.allows_tool(grant, "Atlas.read")
}

pub fn allows_model_is_exact_test() {
  let grant = fixtures.grant()
  assert identity.allows_model(grant, "model-1")
  assert !identity.allows_model(grant, "model-2")
  assert !identity.allows_model(grant, "Model-1")
}

pub fn empty_tools_grant_allows_no_tool_test() {
  let grant = identity.Grant(..fixtures.grant(), tools: [])
  let token = fixtures.issue_at(now: 1000, grant:, lifetime_seconds: 60)
  let assert Ok(verified) = fixtures.verify(token, 1000, "turn-1")
  assert verified.tools == []
  assert !identity.allows_tool(verified, "atlas.read")
}
