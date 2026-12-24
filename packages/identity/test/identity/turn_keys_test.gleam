//// The key pair of turn tokens: its public half and the change of keys.

import gleam/dynamic/decode
import gleam/json
import gleam/string
import identity
import identity/fixtures

fn issue(key: identity.SigningKey) -> String {
  let assert Ok(token) =
    identity.issue_turn_token(
      key,
      fixtures.clock(1000),
      grant: fixtures.grant(),
      lifetime_seconds: 60,
    )
  token
}

fn accepts(key: identity.SigningKey, token: String) -> Bool {
  identity.verify_turn_token(
    key,
    fixtures.clock(1000),
    token:,
    turn_id: "turn-1",
  )
  == Ok(fixtures.grant())
}

fn with_other(key: identity.SigningKey, secret: String) -> identity.SigningKey {
  let assert Ok(key) = identity.accept_other(key, secret)
  key
}

/// Computed with `hmac` and `cryptography` of Python: replicas of the hub have to
/// agree on it across versions, and so does a gateway that saved the keys.
pub fn the_pair_and_the_token_of_a_secret_are_fixed_test() -> Nil {
  assert identity.public_keys(fixtures.key())
    == "{\"keys\":[{\"kty\":\"OKP\",\"crv\":\"Ed25519\",\"x\":\"Geyr59-w6wH7TdxL0p0Dnm277xxD3QPU6hZA-4-FTr4\",\"kid\":\"1DueJWKXvFk2vcBL5SLItEP3HdkAmiEzeNBoj77KeIM\",\"alg\":\"EdDSA\",\"use\":\"sig\"}]}"
  assert issue(fixtures.key())
    == "eyJhbGciOiJFZERTQSIsInR5cCI6IkpXVCIsImtpZCI6IjFEdWVKV0tYdkZrMnZjQkw1U0xJdEVQM0hka0FtaUV6ZU5Cb2o3N0tlSU0ifQ.eyJpc3MiOiJrdW1vcmVuIiwiYXVkIjoia3Vtb3Jlbi50dXJuIiwidHVybiI6InR1cm4tMSIsInNlc3Npb24iOiJzZXNzaW9uLTEiLCJjbGFpbSI6MywiYWdlbnQiOiJhZ2VudC0xIiwibW9kZWwiOiJtb2RlbC0xIiwidG9vbHMiOlsiYXRsYXMucmVhZCJdLCJleHAiOjEwNjB9.uxPN0C_EK-kWL8qbptT0C_Dktn8LLIjhFTec5PQU3Su3v9VHtPEpR3rQB7MvlswurP0XgCq79GZqOiyZbzEvBw"
}

pub fn public_keys_hold_no_secret_test() -> Nil {
  let keys =
    fixtures.key()
    |> with_other(fixtures.other_secret)
    |> identity.public_keys
  assert !string.contains(keys, fixtures.secret)
  assert !string.contains(keys, fixtures.other_secret)
  assert !string.contains(keys, "\"d\"")
  let decoder =
    decode.at(["keys"], decode.list(decode.at(["kid"], decode.string)))
  let assert Ok([current, other]) = json.parse(keys, decoder)
  assert current != other
}

/// First the new key is accepted, then it signs, then the old one leaves. A
/// token passes at each step and at the one after it.
pub fn no_token_is_lost_while_keys_change_test() -> Nil {
  let old = fixtures.key()
  let announced = with_other(old, fixtures.other_secret)
  let changed = with_other(fixtures.other_key(), fixtures.secret)
  let new = fixtures.other_key()
  assert accepts(announced, issue(old))
  assert accepts(changed, issue(announced))
  assert accepts(announced, issue(changed))
  assert accepts(new, issue(changed))
  // Without the steps between them the two keys share nothing.
  assert !accepts(new, issue(old))
  assert !accepts(old, issue(new))
  assert issue(announced) == issue(old)
}

pub fn a_short_other_key_is_refused_test() -> Nil {
  assert identity.accept_other(fixtures.key(), "short")
    == Error(identity.KeyTooShort)
}
