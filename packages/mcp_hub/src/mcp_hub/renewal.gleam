//// Gets the next key of a person before the last one is too old. A refresh token
//// works once, so of all calls at the same time only one asks the provider.

import gleam/option.{None, Some}
import gleam/result
import mcp_hub/catalog.{type Server}
import mcp_hub/ports
import mcp_hub/server_key.{type Refusal, NotConnected, Store}
import mcp_hub/sign_in
import mcp_hub/vault

/// Waits while another call asks the provider, for `pauses` at most. After an `Ok`
/// the stored key holds for the next minutes.
pub fn fresh(
  keys: ports.Keys,
  name: String,
  url: String,
  person: String,
  pauses: Int,
) -> Result(Nil, Refusal) {
  use #(sealed, grant) <- result.try(server_key.grant(keys, name, url, person))
  use age <- result.try(keys.age(sealed) |> result.map_error(Store))
  let again = fn() {
    case pauses > 0 {
      True -> {
        keys.pause()
        fresh(keys, name, url, person, pauses - 1)
      }
      False -> Error(Store(ports.StoreUnavailable))
    }
  }
  let over = fn() {
    use _ <- result.try(keys.drop(sealed) |> result.map_error(Store))
    Error(NotConnected(name))
  }
  case age, grant.refresh {
    ports.Fresh, _ -> Ok(Nil)
    // Somebody else asks the provider, or has put another key in its place.
    ports.Asked, _ | ports.Replaced, _ -> again()
    ports.Old, None -> over()
    ports.Old, Some(refresh) -> {
      use secret <- result.try(server_key.client_secret(
        keys,
        name,
        grant.token_endpoint,
      ))
      case sign_in.renew(keys.ask, grant, refresh, url, secret) {
        Ok(#(next, seconds)) -> {
          use next <- result.try(
            vault.seal(
              keys.vault,
              name,
              sealed.owner,
              sealed.header,
              url,
              sign_in.grant_to_text(next),
            )
            |> result.replace_error(server_key.defect(name, "is not encrypted")),
          )
          use kept <- result.try(
            keys.renew(sealed, next, seconds) |> result.map_error(Store),
          )
          case kept {
            True -> Ok(Nil)
            // The person took it back or gave another one meanwhile.
            False -> again()
          }
        }
        Error(ports.GrantOver) -> over()
        Error(ports.ProviderSilent) -> Error(Store(ports.StoreUnavailable))
        Error(ports.ProviderBroken(detail:)) ->
          Error(server_key.defect(name, "got no next one: " <> detail))
      }
    }
  }
}

/// Notes the key that the next call of a person goes out with. Run the answer when
/// the server refuses that call: this key, and none that replaced it, is then old
/// if it has a refresh token. Another one stays, for the person to replace.
pub fn watch(
  keys: ports.Keys,
  name: String,
  server: Server,
  person: String,
) -> fn() -> Result(Nil, Refusal) {
  let sent = case server.key {
    catalog.Personal(_) ->
      option.from_result(server_key.grant(keys, name, server.url, person))
    catalog.Shared -> None
  }
  fn() {
    case sent {
      None -> Ok(Nil)
      Some(#(sealed, grant)) ->
        case grant.refresh {
          None -> Ok(Nil)
          Some(_) -> keys.expire(sealed) |> result.map_error(Store)
        }
    }
  }
}
