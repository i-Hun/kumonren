//// One try to sign in at the provider. Its secret stays in a cookie of the
//// browser that began, so nobody else can finish it.

import gleam/result
import people/secret.{type Secret}

/// It holds a secret, so it goes into the cookie and nowhere else.
pub opaque type Attempt {
  Attempt(secret: Secret)
}

/// A new secret for every sign-in.
pub fn new() -> Attempt {
  Attempt(secret.new())
}

/// The secret itself, for the cookie only.
pub fn to_text(attempt: Attempt) -> String {
  secret.to_text(attempt.secret)
}

/// The attempt that `to_text` wrote.
pub fn from_text(text: String) -> Result(Attempt, secret.NotASecret) {
  secret.from_text(text) |> result.map(Attempt)
}

/// The digest under which the database notes that the attempt was used.
pub fn id(attempt: Attempt) -> String {
  secret.digest(attempt.secret)
}

/// The provider sends it back with the browser.
pub fn state(attempt: Attempt) -> String {
  secret.value_for(attempt.secret, "state")
}

/// The provider puts it into the token.
pub fn nonce(attempt: Attempt) -> String {
  secret.value_for(attempt.secret, "nonce")
}

/// The provider gives the token only to the one who knows it (PKCE).
pub fn verifier(attempt: Attempt) -> String {
  secret.value_for(attempt.secret, "verifier")
}
