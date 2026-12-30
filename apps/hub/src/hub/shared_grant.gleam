//// The mark of the grant of a shared thread, apart so that every guard of a
//// route can read it without the rest of it.

/// Every route of a turn token refuses this agent unless it says otherwise.
pub const agent = "shared"

/// The only tool a shared turn may be granted.
pub const create_card = "create_card"
