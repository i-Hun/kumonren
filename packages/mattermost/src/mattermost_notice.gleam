//// A public file of the mattermost module beside `mattermost`, which is full:
//// what a failed send says about a message that goes out only once.

import ffi
import mattermost.{type ApiFailure}
import mattermost/rest

/// Whether the chat may have the message all the same: the post left and no
/// usable reply came back.
pub fn may_have_gone(failure: ApiFailure) -> Bool {
  case failure {
    rest.NoReply(ffi.HttpTimeout)
    | rest.NoReply(ffi.HttpBroken)
    | rest.ReplyTooLong(bytes: _)
    | rest.UnexpectedReply(_)
    | rest.UnexpectedFiles(count: _) -> True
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
    | rest.NoFiles
    | rest.OutsideWindow
    | rest.OverLimit -> !may_have_gone(failure)
  }
}
