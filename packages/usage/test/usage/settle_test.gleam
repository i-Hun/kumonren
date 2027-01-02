import usage
import usage/database
import usage/settle/handler.{type Command, Command}

const command =
  Command(
    request_id: "r-1",
    model_actual: "model-1",
    input_tokens: 10,
    output_tokens: 20,
    cost_micro: 50,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
  )

fn settle(
  store: usage.Store,
  command: Command,
) -> Result(usage.Outcome, usage.Refusal) {
  usage.settle(
    store,
    request_id: command.request_id,
    model_actual: command.model_actual,
    input_tokens: command.input_tokens,
    output_tokens: command.output_tokens,
    cached_input_tokens: command.cached_input_tokens,
    cache_write_tokens: command.cache_write_tokens,
    cost_micro: command.cost_micro,
  )
}

pub fn invalid_settlement_fields_are_named_even_when_the_pool_is_offline_test() -> Nil {
  let store = database.offline_store()
  let refused = fn(change) {
    let assert Error(usage.Invalid(field:)) = settle(store, change)
    field
  }
  assert refused(Command(..command, request_id: "")) == "request_id"
  assert refused(Command(..command, model_actual: "a b")) == "model_actual"
  assert refused(Command(..command, input_tokens: 0)) == "input_tokens"
  assert refused(Command(..command, output_tokens: -1)) == "output_tokens"
  assert refused(Command(..command, cost_micro: -1)) == "cost_micro"
}
