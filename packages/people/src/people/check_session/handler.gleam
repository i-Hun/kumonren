//// Slice: does the session of an open answer still hold. It only reads: it is
//// no request of the person, so it keeps no session alive, and it does not ask
//// the provider. When the provider has to confirm the person the answer is no,
//// and the next request asks it.

import gleam/option.{type Option, None, Some}
import gleam/result
import people/database
import people/domain
import people/ports
import people/secret.{type Secret}
import people/session_store

/// `True` holds only for the moment of the call.
pub fn handle(
  store: database.Scope,
  provider: Option(ports.Provider),
  secret: Secret,
) -> Result(Bool, ports.StoreError) {
  use found <- result.map(session_store.read_session(
    store,
    secret.digest(secret),
  ))
  case found {
    None -> False
    Some(session) ->
      case domain.judge(session, ports.issuer(provider)) {
        domain.Good -> True
        domain.Unconfirmed(..) | domain.Over -> False
      }
  }
}
