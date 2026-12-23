//// One try to sign in at the provider. Its secret stays in a cookie of the
//// browser that began, so nobody else can finish it.

import people/secret.{type Secret}

pub opaque type Attempt {
  Attempt(secret: Secret)
}

pub fn new() -> Attempt {
  Attempt(secret.new())
}

pub fn to_text(attempt: Attempt) -> String {
  secret.to_text(attempt.secret)
}

pub fn from_text(text: String) -> Result(Attempt, Nil) {
  case secret.from_text(text) {
    Ok(secret) -> Ok(Attempt(secret))
    Error(Nil) -> Error(Nil)
  }
}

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
