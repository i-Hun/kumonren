//// The second public file of the mattermost module, because `mattermost` is
//// full: what another platform knew of the chat. Its handled posts are written
//// with `mattermost.handled`.

import gleam/result
import mattermost
import mattermost/imported/handler
import mattermost/imported/postgres
import pog

/// What became of a link. Only `Linked` changed something.
pub type Outcome {
  Linked
  AlreadyLinked
  /// An import made this link once, and it is not there any more.
  ImportedBefore
  /// Another person has the account.
  AccountTaken
  /// The person has another account.
  PersonHasAnother
}

/// Links the account of this chat to the person, unless either of them has
/// another link or an import made this one before. The caller checks that the
/// person may work.
pub fn link(
  database: pog.Connection,
  surface surface: mattermost.Surface,
  account account: String,
  person person: String,
) -> Result(Outcome, mattermost.Failure) {
  let surface = mattermost.conversation(surface)
  use outcome <- result.map(postgres.link(database, surface, account, person))
  case outcome {
    handler.Linked -> Linked
    handler.AlreadyLinked -> AlreadyLinked
    handler.ImportedBefore -> ImportedBefore
    handler.AccountTaken -> AccountTaken
    handler.PersonHasAnother -> PersonHasAnother
  }
}

/// The bot answers nothing written before now. `overlap_ms` is how far the
/// reader looks back behind a cursor. It drops no link and no code.
pub fn read_from_now(
  database: pog.Connection,
  overlap_ms overlap_ms: Int,
) -> Result(Nil, mattermost.Failure) {
  postgres.read_from_now(database, overlap_ms)
}
