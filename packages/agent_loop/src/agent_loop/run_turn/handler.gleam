//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük):
//// packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// One turn: journal first, then the effect; pair every call with one result.

import agent_loop/ports
import agent_loop/run_turn/calls
import agent_loop/run_turn/domain
import agent_loop/run_turn/output_budget
import gleam/list
import gleam/option.{None, Some}

type State {
  State(messages: List(ports.Message), entries: List(domain.Entry))
}

/// Start a new turn or continue a saved transcript with the same call.
pub fn run(
  ports: domain.Ports,
  config: domain.Config,
  entries: List(domain.Entry),
) -> domain.RunResult {
  let state = State(messages: calls.messages(entries), entries: entries)
  case start(ports, config, state) {
    #(outcome, final) ->
      domain.RunResult(outcome: outcome, entries: final.entries)
  }
}

fn start(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
) -> #(domain.Outcome, State) {
  case calls.pending(state.messages) {
    [] ->
      case calls.ended(state.messages) {
        Some(text) -> stop_turn(ports, config, state, text)
        None -> first_request(ports, config, state)
      }
    pending ->
      run_batches(ports, config, state, calls.plan(pending, config.tools))
  }
}

fn first_request(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
) -> #(domain.Outcome, State) {
  inject_and_request(ports, config, state, ports.steering())
}

/// The model replied without calls. Queued input opens the next request;
/// otherwise the turn is finished.
fn stop_turn(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  text: String,
) -> #(domain.Outcome, State) {
  let steering = ports.steering()
  let follow_up = ports.follow_up()
  case list.append(steering, follow_up) {
    [] -> #(domain.Finished(text), state)
    texts -> inject_and_request(ports, config, state, texts)
  }
}

fn inject_and_request(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  texts: List(String),
) -> #(domain.Outcome, State) {
  let batch = list.map(texts, fn(text) { domain.Said(ports.User(text)) })
  case commit(ports, state, batch) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) -> request(ports, config, next)
  }
}

fn request(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
) -> #(domain.Outcome, State) {
  case ports.control() {
    domain.StopRequested -> #(domain.Stopped, state)
    domain.PauseRequested -> #(domain.Paused, state)
    domain.Continue -> {
      let number = 1 + calls.assistant_count(state.messages)
      case number > config.request_limit {
        True -> #(domain.Failed(domain.TooManyRequests), state)
        False -> send_request(ports, config, state, number)
      }
    }
  }
}

fn send_request(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  number: Int,
) -> #(domain.Outcome, State) {
  let request =
    domain.ModelRequest(
      number: number,
      messages: state.messages,
      tools: config.tools,
      max_output_tokens: output_budget.max_output_tokens(config, state.messages),
    )
  case ports.complete(request) {
    Error(ports.Unavailable) -> #(domain.Failed(domain.ModelUnavailable), state)
    Error(ports.Denied(code)) -> #(
      domain.Failed(domain.ModelDenied(code)),
      state,
    )
    Ok(completion) -> dispatch(ports, config, state, completion)
  }
}

fn dispatch(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  completion: domain.Completion,
) -> #(domain.Outcome, State) {
  let taken =
    list.append(calls.call_ids(state.messages), calls.dispatched(state.entries))
  let unique = calls.unique_calls(completion.tool_calls, taken)
  let batch = [domain.Said(ports.Assistant(completion.text, unique))]
  case commit(ports, state, batch) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) ->
      case unique {
        [] -> stop_turn(ports, config, next, completion.text)
        calls_made ->
          case completion.finish {
            domain.Length -> length_turn(ports, config, next, calls_made)
            _ ->
              run_batches(
                ports,
                config,
                next,
                calls.plan(calls_made, config.tools),
              )
          }
      }
  }
}

/// A response cut by the output limit is never executed. The next request sees
/// why each call has no result.
fn length_turn(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  calls_made: List(ports.ToolCall),
) -> #(domain.Outcome, State) {
  let batch =
    list.map(calls_made, fn(call) {
      domain.Said(ports.ToolResult(call.id, domain.length_text))
    })
  case commit(ports, state, batch) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) -> after_batch(ports, config, next, [])
  }
}

fn run_batches(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  batches: List(domain.Batch),
) -> #(domain.Outcome, State) {
  case batches {
    [] -> request(ports, config, state)
    [batch, ..rest] ->
      case ports.control() {
        domain.Continue -> execute_batch(ports, config, state, batch, rest)
        domain.PauseRequested -> #(domain.Paused, state)
        domain.StopRequested -> stop_remaining(ports, state, batches)
      }
  }
}

fn stop_remaining(
  ports: domain.Ports,
  state: State,
  batches: List(domain.Batch),
) -> #(domain.Outcome, State) {
  let batch =
    list.map(calls.flatten(batches), fn(call) {
      domain.Said(ports.ToolResult(call.id, domain.aborted_text))
    })
  case commit(ports, state, batch) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) -> #(domain.Stopped, next)
  }
}

fn execute_batch(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  batch: domain.Batch,
  rest: List(domain.Batch),
) -> #(domain.Outcome, State) {
  case batch {
    domain.SharedCalls(shared) -> run_shared(ports, config, state, shared, rest)
    domain.ExclusiveCall(call) ->
      run_exclusive(ports, config, state, call, rest)
  }
}

fn run_shared(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  shared: List(ports.ToolCall),
  rest: List(domain.Batch),
) -> #(domain.Outcome, State) {
  let runnable = calls.executable(shared, config.tools)
  let reports = case runnable {
    [] -> []
    _ -> ports.execute(runnable)
  }
  let batch =
    calls.results(shared, config.tools, reports)
    |> list.map(fn(result) { domain.Said(result) })
  case commit(ports, state, batch) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) -> after_batch(ports, config, next, rest)
  }
}

fn run_exclusive(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  call: ports.ToolCall,
  rest: List(domain.Batch),
) -> #(domain.Outcome, State) {
  case list.contains(calls.dispatched(state.entries), call.id) {
    // A journaled dispatch without a result may have had an effect.
    True ->
      finish_one(
        ports,
        config,
        state,
        call.id,
        domain.unknown_outcome_text,
        rest,
      )
    False ->
      case calls.tool_problem(call, config.tools) {
        Some(problem) ->
          finish_one(ports, config, state, call.id, problem, rest)
        None -> dispatch_effect(ports, config, state, call, rest)
      }
  }
}

fn dispatch_effect(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  call: ports.ToolCall,
  rest: List(domain.Batch),
) -> #(domain.Outcome, State) {
  case commit(ports, state, [domain.Dispatched(call.id)]) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) -> {
      let reports = ports.execute([call])
      let content = calls.content_for_call(call, config.tools, reports)
      finish_one(ports, config, next, call.id, content, rest)
    }
  }
}

fn finish_one(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  call_id: String,
  content: String,
  rest: List(domain.Batch),
) -> #(domain.Outcome, State) {
  let batch = [domain.Said(ports.ToolResult(call_id, content))]
  case commit(ports, state, batch) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) -> after_batch(ports, config, next, rest)
  }
}

/// Steering is read after every batch. It never lands between a call and its
/// result, so remaining batches are skipped first.
fn after_batch(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  rest: List(domain.Batch),
) -> #(domain.Outcome, State) {
  let steering = ports.steering()
  case steering {
    [] -> run_batches(ports, config, state, rest)
    texts ->
      case rest {
        [] -> inject_and_request(ports, config, state, texts)
        _ -> {
          let skipped =
            calls.flatten(rest)
            |> list.map(fn(call) {
              domain.Said(ports.ToolResult(call.id, domain.skipped_text))
            })
          case commit(ports, state, skipped) {
            Error(error) -> #(domain.JournalLost(error), state)
            Ok(next) -> inject_and_request(ports, config, next, texts)
          }
        }
      }
  }
}

fn commit(
  ports: domain.Ports,
  state: State,
  batch: List(domain.Entry),
) -> Result(State, ports.PortError) {
  case ports.record(batch) {
    Ok(Nil) ->
      Ok(State(
        messages: list.append(state.messages, calls.messages(batch)),
        entries: list.append(state.entries, batch),
      ))
    Error(error) -> Error(error)
  }
}
