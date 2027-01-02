//// Delivery policy for notices sent by the poller.

import hub/context.{type Mattermost}
import hub/mattermost/log
import mattermost
import mattermost_notice

/// Returns success when the caller should mark the notice handled: delivery
/// succeeded, is ambiguous, or cannot succeed.
pub fn send(
  bot: Mattermost,
  channel: String,
  text: String,
) -> Result(Nil, log.Postponed) {
  case bot.api.send(channel, text, []) {
    Ok(Nil) -> Ok(Nil)
    // It goes out when the account writes, so there is nothing to log.
    Error(failure) if failure == mattermost.outside_window -> Error(log.Waiting)
    Error(failure) -> {
      let sent = Error(mattermost.api_failure_to_string(failure))
      let logged = log.failed(sent, "a notice")
      let next = mattermost_notice.next(bot.api.surface, failure, once: False)
      case
        next == mattermost_notice.Never
        || mattermost_notice.may_have_gone(failure)
      {
        True -> Ok(Nil)
        False -> logged
      }
    }
  }
}
