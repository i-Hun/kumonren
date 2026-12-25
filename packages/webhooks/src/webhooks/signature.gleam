//// Signatures of the open standard Standard Webhooks (standardwebhooks.com), for
//// which programs find a ready library in their language. Pure.

import gleam/bit_array
import gleam/crypto
import gleam/int

/// The secret of one address. Another salt gives another secret.
pub fn secret(master: String, salt: String) -> BitArray {
  <<"kumonren.webhook/":utf8, salt:utf8>>
  |> crypto.hmac(crypto.Sha256, <<master:utf8>>)
}

/// The secret as the libraries of the standard take it.
pub fn shown(secret: BitArray) -> String {
  "whsec_" <> bit_array.base64_encode(secret, True)
}

/// The headers of a message that is sent now, in Unix seconds.
pub fn headers(
  secret: BitArray,
  id: String,
  sent_at: Int,
  body: String,
) -> List(#(String, String)) {
  let time = int.to_string(sent_at)
  let signature =
    <<id:utf8, ".":utf8, time:utf8, ".":utf8, body:utf8>>
    |> crypto.hmac(crypto.Sha256, secret)
    |> bit_array.base64_encode(True)
  [
    #("webhook-id", id),
    #("webhook-timestamp", time),
    #("webhook-signature", "v1," <> signature),
  ]
}
