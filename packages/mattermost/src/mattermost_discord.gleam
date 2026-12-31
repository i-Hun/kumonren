//// A public file of the mattermost module, because `mattermost` is full: the
//// connection to the Gateway of Discord.

import mattermost/discord/session
import mattermost/discord/web
import mattermost/since_restore

/// What a client of Discord has to say about itself.
pub const user_agent = web.user_agent

/// What one connection to the Gateway leaves for the next.
pub type Session =
  session.Session

pub const new_session = session.new

/// Where the next connection goes: back to its session, or to a new one.
pub const address = session.address

/// Keeps what a frame brought and says what to do next.
pub const hear = since_restore.discord_hear

/// The frame that says that the hub is there.
pub const beat = session.beat

/// Reads what was written while no session held from the history of the channels
/// that were written in before. The answer names the channels that failed.
pub const catch_up = since_restore.discord_catch_up
