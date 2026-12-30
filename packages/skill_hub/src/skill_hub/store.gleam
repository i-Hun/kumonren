//// Concrete PostgreSQL connections for the skill tables and the registry.

import pog.{type Connection}
import registry
import skill_hub/domain

pub type Database {
  Pool(connection: Connection)
  Within(connection: Connection)
}

pub type Refusal =
  domain.Refusal(registry.Refusal)

pub type Store {
  Store(database: Database, offered: domain.Offered)
}

pub fn new(database: Database) -> Store {
  Store(database:, offered: domain.Offered([], []))
}

/// Pool writes open their own transaction. A curator's writes stay under the
/// caller's locks and only commit when the caller commits.
pub fn versions(database: Database) -> registry.Store {
  case database {
    Pool(connection) -> registry.postgres(connection)
    Within(connection) -> registry.in_transaction(connection)
  }
}
