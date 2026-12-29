//// The bot of Teams: how it posts, and how it takes what Microsoft sends.

import gleam/option.{type Option, None, Some}
import gleam/time/timestamp
import hub/mattermost/settings.{type Settings}
import mattermost
import pog

/// Takes a call of Microsoft to the bot: the `authorization` header and the
/// body.
pub type Intake =
  fn(Option(String), BitArray) -> Result(Nil, mattermost.TeamsRefused)

pub fn api(
  database: pog.Connection,
  app_id: String,
  password: String,
  tenant: String,
) -> mattermost.Api {
  let bot = mattermost.teams_bot(app_id, password, tenant)
  mattermost.teams(database, hosts: mattermost.teams_hosts, bot:, now: unix_ms)
}

/// `None` with another chat, which Microsoft does not call.
pub fn intake(database: pog.Connection, chat: Settings) -> Option(Intake) {
  case chat {
    settings.Teams(app_id:, password:, tenant:) -> {
      let bot = mattermost.teams_bot(app_id, password, tenant)
      Some(intake_at(database, mattermost.teams_hosts, bot))
    }
    settings.Mattermost(..)
    | settings.Slack(..)
    | settings.Telegram(..)
    | settings.Discord(..)
    | settings.WhatsApp(..) -> None
  }
}

/// `intake` against another place, for a stand-in of Microsoft in tests.
pub fn intake_at(
  database: pog.Connection,
  hosts: mattermost.TeamsHosts,
  bot: mattermost.TeamsBot,
) -> Intake {
  fn(authorization, body) {
    mattermost.teams_receive(
      database,
      hosts,
      bot,
      authorization,
      body,
      unix_ms(),
    )
  }
}

fn unix_ms() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds * 1000
}
