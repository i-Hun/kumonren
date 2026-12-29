//// The signature, against the example of the standard.

import gleam/bit_array
import gleam/string
import webhooks/signature

pub fn a_library_of_the_standard_accepts_the_signature_test() -> Nil {
  let assert Ok(secret) =
    bit_array.base64_decode("MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw")
  let id = "msg_p5jXN8AQM9LWM0D4loKWxJek"
  assert signature.headers(secret, id, 1_614_265_330, "{\"test\": 2432232314}")
    == [
      #("webhook-id", id),
      #("webhook-timestamp", "1614265330"),
      #("webhook-signature", "v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE="),
    ]
  assert signature.shown(secret) == "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw"
}

pub fn each_salt_gives_a_secret_of_its_own_test() -> Nil {
  let first = signature.shown(signature.secret("master", "a"))
  assert first == signature.shown(signature.secret("master", "a"))
  assert first != signature.shown(signature.secret("master", "b"))
  assert first != signature.shown(signature.secret("other", "a"))
  assert string.starts_with(first, "whsec_")
}
