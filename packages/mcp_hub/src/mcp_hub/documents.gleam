//// The PostgreSQL adapters of the documents.

import mcp_hub/add_document/postgres as add_postgres
import mcp_hub/ports
import mcp_hub/read_document/postgres as read_postgres
import mcp_hub/verify_citations/postgres as verify_postgres
import pog

pub fn postgres(db: pog.Connection) -> ports.DocumentStore {
  ports.DocumentStore(
    add: fn(name, sha256, body) { add_postgres.add(db, name, sha256, body) },
    read: fn(name, turn_id) { read_postgres.read(db, name, turn_id) },
    documents_read_by: fn(turn_id) {
      verify_postgres.documents_read_by(db, turn_id)
    },
  )
}
