//// The helper that runs callers side by side, without a database.

import usage
import usage/database

/// The four connections of the pool can be too few on a loaded machine, and then
/// a count of the answers says nothing about why it is wrong.
pub fn an_answer_to_try_again_is_named_test() -> Nil {
  assert database.try_again_among([Ok(usage.Done), Error(usage.TryAgain)])
    == ["Error(TryAgain)"]
  assert database.try_again_among([#(Ok(usage.Done), Error(usage.TryAgain))])
    == ["#(Ok(Done), Error(TryAgain))"]
  assert database.try_again_among([Ok(usage.Done), Error(usage.AlreadySent)])
    == []
}
