import ffi
import gleam/list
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

fn after(failure: mattermost.ApiFailure) -> mattermost_notice.Next {
  mattermost_notice.next(mattermost.on_mattermost, failure, once: True)
}

pub fn a_closed_address_is_never_asked_again_test() -> Nil {
  use failure <- list.each([
    mattermost.refused(400),
    mattermost.refused(403),
    mattermost.refused(410),
    rest.Declined("channel_not_found"),
    rest.Declined("is_archived"),
    rest.Declined("thread_not_found"),
    rest.CutShort(mattermost.refused(403)),
  ])
  assert after(failure) == mattermost_notice.Never
}

pub fn a_limit_and_a_bad_token_are_asked_again_test() -> Nil {
  use failure <- list.each([
    mattermost.refused(429),
    mattermost.refused(401),
    mattermost.refused(413),
    rest.Declined("ratelimited"),
    rest.Declined("invalid_auth"),
    rest.NoReply(ffi.HttpUnreachable),
    mattermost.outside_window,
  ])
  assert after(failure) == mattermost_notice.Later
}

pub fn a_status_means_what_the_chat_means_by_it_test() -> Nil {
  let next = fn(surface, status) {
    mattermost_notice.next(surface, mattermost.refused(status), once: False)
  }
  // Meta answers 400 to a limit, Telegram 404 to an unknown token, and the proxy
  // before a Mattermost that restarts 404 to everything.
  assert next(mattermost.on_whatsapp, 400) == mattermost_notice.Later
  assert next(mattermost.on_telegram, 404) == mattermost_notice.Later
  assert next(mattermost.on_mattermost, 404) == mattermost_notice.Later
  assert next(mattermost.on_discord, 404) == mattermost_notice.Never
  assert next(mattermost.on_telegram, 403) == mattermost_notice.Never
}

pub fn only_a_message_that_must_not_go_twice_counts_as_sent_test() -> Nil {
  let lost = rest.NoReply(ffi.HttpTimeout)
  let next = mattermost_notice.next(mattermost.on_slack, lost, once: _)
  assert next(True) == mattermost_notice.CountsAsSent
  assert next(False) == mattermost_notice.Later
}
