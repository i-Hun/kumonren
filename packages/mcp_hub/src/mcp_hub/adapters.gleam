//// The PostgreSQL ports assembled for the hub.

import ffi
import mcp_hub/catalog_store/texts
import mcp_hub/key_store/postgres as key_postgres
import mcp_hub/ports
import mcp_hub/provider/http as provider
import mcp_hub/vault.{type Vault}
import pog

pub fn keys(
  database: pog.Connection,
  vault: Vault,
  ask: fn(String, List(#(String, String))) ->
    Result(String, ports.ProviderError),
) -> ports.Keys {
  let web = fn(url, body) { provider.web(ffi.trust.system, url, body) }
  key_postgres.keys(database, vault, ask, web, texts.current)
}

pub const connections_in_transaction = key_postgres.connections_in_transaction

pub fn documents(database: pog.Connection) -> pog.Connection {
  database
}

pub fn reaching(
  keys: ports.Keys,
  ask: fn(String, List(#(String, String))) ->
    Result(String, ports.ProviderError),
  web: ports.Web,
) -> ports.Keys {
  ports.Keys(..keys, ask:, web:)
}

/// Asks a provider that an authority of the system vouches for.
pub fn ask(
  url: String,
  fields: List(#(String, String)),
) -> Result(String, ports.ProviderError) {
  provider.ask(ffi.trust.system, url, fields)
}

/// The same keys, asked at servers and providers that these authorities vouch for
/// too.
pub fn trusting(keys: ports.Keys, authorities: ffi.Authorities) -> ports.Keys {
  ports.Keys(
    ..keys,
    ask: fn(url, fields) { provider.ask(authorities, url, fields) },
    web: fn(url, body) { provider.web(authorities, url, body) },
  )
}
