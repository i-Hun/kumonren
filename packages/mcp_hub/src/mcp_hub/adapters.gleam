//// The PostgreSQL adapters of the slices that share the store of documents.

import mcp_hub/add_document/postgres as add
import mcp_hub/ports
import mcp_hub/read_document/postgres as read
import mcp_hub/verify_citations/postgres as verify
import pog

/// The documents in the database of the hub.
pub fn documents(db: pog.Connection) -> ports.DocumentStore {
  ports.DocumentStore(
    add: fn(name, sha256, body) { add.add(db, name, sha256, body) },
    read: fn(name, turn_id) { read.read(db, name, turn_id) },
    documents_read_by: fn(turn_id) { verify.documents_read_by(db, turn_id) },
  )
}
