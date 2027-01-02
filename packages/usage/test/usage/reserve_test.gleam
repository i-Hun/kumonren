import usage
import usage/database
import usage/reserve/handler.{type Command, Command}

fn command() -> Command {
  Command(
    request_id: "r-1",
    turn_id: "t-1",
    account: "a-1",
    period: "2026-12",
    route: "chat",
    request_digest: "sha256:abc",
    price_version: "v1",
    maximum_micro: 100,
    turn_limit_micro: 1000,
    turn_request_limit: 3,
    shares: [],
  )
}

fn reserve(
  store: usage.Store,
  command: Command,
) -> Result(usage.Outcome, usage.Refusal) {
  usage.reserve(
    store,
    request_id: command.request_id,
    turn_id: command.turn_id,
    account: command.account,
    period: command.period,
    route: command.route,
    request_digest: command.request_digest,
    price_version: command.price_version,
    maximum_micro: command.maximum_micro,
    turn_limit_micro: command.turn_limit_micro,
    turn_request_limit: command.turn_request_limit,
    shares: command.shares,
  )
}

pub fn invalid_reservation_fields_are_named_even_when_the_pool_is_offline_test() -> Nil {
  let base = command()
  let store = database.offline_store()
  let refused = fn(change) {
    let assert Error(usage.Invalid(field:)) = reserve(store, change)
    field
  }
  assert refused(Command(..base, request_id: "")) == "request_id"
  assert refused(Command(..base, turn_id: "a b")) == "turn_id"
  assert refused(Command(..base, account: "ж")) == "account"
  assert refused(Command(..base, period: "")) == "period"
  assert refused(Command(..base, route: "a/b c")) == "route"
  assert refused(Command(..base, request_digest: "")) == "request_digest"
  assert refused(Command(..base, price_version: "")) == "price_version"
  assert refused(Command(..base, maximum_micro: -1)) == "maximum_micro"
  assert refused(Command(..base, maximum_micro: usage.max_micro + 1))
    == "maximum_micro"
  assert refused(Command(..base, turn_limit_micro: -1)) == "turn_limit_micro"
  assert refused(Command(..base, turn_request_limit: 0)) == "turn_request_limit"
}
