//// Compare restored skill shares with a newer record without granting access.

import skill_hub/restore_access/postgres

/// Every share in force now.
pub const current_shares = postgres.current

/// Takes back shares absent from the newer rights record; never grants any.
pub const limit_shares = postgres.limit
