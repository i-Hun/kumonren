//// A public file of the mattermost module beside `mattermost`, which is full:
//// what goes out only once, and what a failed send says about it.

import ffi
import gleam/bool
import mattermost.{type ApiFailure, type Surface}
import mattermost/ports
import mattermost/posts/postgres as posts
import mattermost/rest

/// Kept before a send into a shared thread, and dropped if the chat refused it.
pub const sending_part = posts.sending_part

pub const part_refused = posts.part_refused

pub const sending_card = posts.sending_card

pub const card_refused = posts.card_refused

pub const card = ports.Card

/// Records a send that did not work, and says for how many seconds none has.
pub const not_taken = posts.not_taken

/// There is no reply to the call.
pub const no_reply = rest.NoReply

/// What is left to do after a send that failed.
pub type Next {
  /// The chat may have it, and it must not go twice.
  CountsAsSent
  Later
  /// The chat will not take it, however often it is asked.
  Never
}

/// The one rule for what follows a failed send. `once`: a second copy is worse
/// than none.
pub fn next(surface: Surface, failure: ApiFailure, once once: Bool) -> Next {
  use <- bool.guard(is_final(surface, failure), Never)
  case once && !surely_not_sent(failure) {
    True -> CountsAsSent
    False -> Later
  }
}

/// The address is gone, or the bot may not write there. A limit of requests and
/// a token that does not work say nothing of the message.
fn is_final(surface: Surface, failure: ApiFailure) -> Bool {
  case failure {
    // Meta answers 400 to a limit too.
    rest.Refused(_) if surface == mattermost.on_whatsapp -> False
    // Telegram does not know the token, and the proxy before a Mattermost that
    // restarts knows no address.
    rest.Refused(404)
      if surface == mattermost.on_telegram || surface == mattermost.on_mattermost
    -> False
    rest.Refused(400)
    | rest.Refused(403)
    | rest.Refused(404)
    | rest.Refused(410) -> True
    rest.Declined("channel_not_found")
    | rest.Declined("is_archived")
    | rest.Declined("not_in_channel")
    | rest.Declined("thread_not_found") -> True
    rest.CutShort(failure) -> is_final(surface, failure)
    rest.Refused(status: _)
    | rest.Declined(error: _)
    | rest.NoReply(_)
    | rest.ReplyTooLong(bytes: _)
    | rest.UnexpectedReply(_)
    | rest.UnexpectedFiles(count: _)
    | rest.UnexpectedId(id: _)
    | rest.UnexpectedAddress
    | rest.Unstored
    | rest.Unkept
    | rest.NoFiles
    | rest.OutsideWindow
    | rest.OverLimit -> False
  }
}

/// Whether the chat may have the message all the same: the post left and no
/// usable reply came back.
pub fn may_have_gone(failure: ApiFailure) -> Bool {
  case failure {
    rest.NoReply(ffi.HttpTimeout)
    | rest.NoReply(ffi.HttpBroken)
    | rest.ReplyTooLong(bytes: _)
    | rest.UnexpectedReply(_)
    | rest.UnexpectedFiles(count: _)
    | rest.Unkept
    | rest.CutShort(_) -> True
    // An id is refused before anything is posted.
    rest.UnexpectedId(id: _)
    | rest.NoReply(ffi.HttpTls)
    | rest.NoReply(ffi.HttpUnreachable)
    | rest.Refused(status: _)
    | rest.Declined(error: _)
    | rest.UnexpectedAddress
    | rest.Unstored
    | rest.NoFiles
    | rest.OutsideWindow
    | rest.OverLimit -> False
  }
}

/// Whether the chat surely has nothing of this message. A server that broke, or
/// a proxy before it, says nothing about the post.
pub fn surely_not_sent(failure: ApiFailure) -> Bool {
  case failure {
    rest.Refused(status:) -> status >= 400 && status < 500 && status != 408
    // Slack answers these when it broke in the middle.
    rest.Declined("fatal_error")
    | rest.Declined("internal_error")
    | rest.Declined("service_unavailable") -> False
    rest.Declined(error: _)
    | rest.NoReply(_)
    | rest.ReplyTooLong(bytes: _)
    | rest.UnexpectedReply(_)
    | rest.UnexpectedFiles(count: _)
    | rest.UnexpectedId(id: _)
    | rest.UnexpectedAddress
    | rest.Unstored
    | rest.Unkept
    | rest.CutShort(_)
    | rest.NoFiles
    | rest.OutsideWindow
    | rest.OverLimit -> !may_have_gone(failure)
  }
}
