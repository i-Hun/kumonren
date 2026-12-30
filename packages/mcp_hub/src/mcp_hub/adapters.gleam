//// The PostgreSQL ports assembled for the hub.

import ffi
import mcp_hub/add_document/postgres as add
import mcp_hub/catalog_store/postgres as catalog_postgres
import mcp_hub/key_store/postgres as key_postgres
import mcp_hub/ports
import mcp_hub/provider/http as provider
import mcp_hub/read_document/postgres as read
import mcp_hub/vault.{type Vault}
import mcp_hub/verify_citations/postgres as verify
import pog

/// The documents in the database of the hub.
pub fn documents(database: pog.Connection) -> ports.DocumentStore {
  ports.DocumentStore(
    add: fn(name, sha256, body) { add.add(database, name, sha256, body) },
    read: fn(name, turn_id) { read.read(database, name, turn_id) },
    documents_read_by: fn(turn_id) {
      verify.documents_read_by(database, turn_id)
    },
  )
}

pub fn keys(
  database: pog.Connection,
  vault: Vault,
  ask: fn(String, List(#(String, String))) ->
    Result(String, ports.ProviderError),
) -> ports.Keys {
  let web = fn(url, body) { provider.web(ffi.trust.system, url, body) }
  key_postgres.keys(database, vault, ask, web, catalog_postgres.current_text)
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
