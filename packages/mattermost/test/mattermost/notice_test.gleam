import ffi
import mattermost
import mattermost/rest
import mattermost_notice

pub fn a_send_without_a_reply_may_have_gone_test() -> Nil {
  assert mattermost_notice.may_have_gone(rest.NoReply(ffi.HttpTimeout))
  assert mattermost_notice.may_have_gone(rest.NoReply(ffi.HttpBroken))
}

pub fn a_send_that_did_not_arrive_has_not_gone_test() -> Nil {
  assert !mattermost_notice.may_have_gone(rest.NoReply(ffi.HttpUnreachable))
  assert !mattermost_notice.may_have_gone(mattermost.refused(500))
  assert !mattermost_notice.may_have_gone(mattermost.outside_window)
}

pub fn only_a_clear_no_says_that_nothing_was_sent_test() -> Nil {
  let surely = mattermost_notice.surely_not_sent
  assert surely(rest.NoReply(ffi.HttpUnreachable))
  assert surely(rest.NoReply(ffi.HttpTls))
  assert surely(mattermost.refused(403))
  assert surely(mattermost.refused(429))
  assert surely(rest.Declined("channel_not_found"))
  assert surely(mattermost.outside_window)
  // The server or a proxy before it gave up; the post may stand.
  assert !surely(mattermost.refused(500))
  assert !surely(mattermost.refused(504))
  assert !surely(mattermost.refused(408))
  assert !surely(rest.Declined("internal_error"))
  assert !surely(rest.NoReply(ffi.HttpTimeout))
  assert !surely(rest.NoReply(ffi.HttpBroken))
}
