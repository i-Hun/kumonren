//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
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
/// `entries` is the journal of one turn: `request_limit` counts its answers.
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
    pending -> resume(ports, config, state, pending)
  }
}

/// A started call without a result may have run: it is never run again.
fn resume(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  pending: List(ports.ToolCall),
) -> #(domain.Outcome, State) {
  let started = calls.started(state.entries)
  let #(unknown, unstarted) =
    list.partition(pending, fn(call) { list.contains(started, call.id) })
  let batch = results_for(unknown, domain.unknown_outcome_text)
  case commit(ports, state, batch) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) ->
      run_batches(ports, config, next, calls.plan(unstarted, config.tools))
  }
}

fn results_for(
  made: List(ports.ToolCall),
  content: String,
) -> List(domain.Entry) {
  list.map(made, fn(call) { domain.Said(ports.ToolResult(call.id, content)) })
}

fn first_request(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
) -> #(domain.Outcome, State) {
  inject_and_request(ports, config, state, [], ports.steering())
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
    texts -> inject_and_request(ports, config, state, [], texts)
  }
}

/// `before` and the new user messages are journaled together.
fn inject_and_request(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  before: List(domain.Entry),
  texts: List(String),
) -> #(domain.Outcome, State) {
  let said = list.map(texts, fn(text) { domain.Said(ports.User(text)) })
  case commit(ports, state, list.append(before, said)) {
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
      messages: calls.paired(state.messages),
      tools: config.tools,
      max_output_tokens: output_budget.max_output_tokens(config, state.messages),
    )
  case ports.complete(request) {
    Error(ports.Unavailable) -> #(domain.Failed(domain.ModelUnavailable), state)
    Error(ports.Denied("budget_exhausted" as code))
    | Error(ports.Denied("turn_limit_reached" as code)) -> #(
      domain.BudgetExhausted(code),
      state,
    )
    Error(ports.Denied("context_too_large")) -> #(
      domain.Failed(domain.ContextTooLarge),
      state,
    )
    Error(ports.Denied("turn_request_limit_reached")) -> #(
      domain.Failed(domain.TooManyRequests),
      state,
    )
    Error(ports.Denied(code)) -> #(
      domain.Failed(domain.ModelDenied(code)),
      state,
    )
    Ok(domain.Completion(text:, tool_calls: [], finish: domain.Length, ..)) ->
      ask_again(ports, config, state, text)
    Ok(completion) -> dispatch(ports, config, state, completion)
  }
}

/// A reply without calls that the output limit cut is no answer. It is journaled
/// together with what the model is told about it, so no restart can take it for
/// one. Its reasoning is long and of no use for the next request.
fn ask_again(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  text: String,
) -> #(domain.Outcome, State) {
  case calls.cut_replies(state.messages) >= domain.cut_replies_limit {
    True -> #(domain.Failed(domain.OutputLimitReached), state)
    False -> {
      let batch = [
        domain.Said(ports.Assistant(text, "", [])),
        domain.Said(ports.User(domain.cut_reply_text)),
      ]
      case commit(ports, state, batch) {
        Error(error) -> #(domain.JournalLost(error), state)
        Ok(next) -> after_batch(ports, config, next, [])
      }
    }
  }
}

/// The reply is journaled before any call of it runs. A reply with calls cut by
/// the output limit is journaled together with its refusals, so no restart can
/// find its calls unanswered.
fn dispatch(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  completion: domain.Completion,
) -> #(domain.Outcome, State) {
  let taken =
    list.append(calls.call_ids(state.messages), calls.started(state.entries))
  let unique = calls.unique_calls(completion.tool_calls, taken)
  let reply =
    domain.Said(ports.Assistant(completion.text, completion.reasoning, unique))
  let cut = case completion.finish {
    domain.Length -> results_for(unique, domain.length_text)
    domain.Stop | domain.ToolUse -> []
  }
  case commit(ports, state, [reply, ..cut]) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) ->
      case unique, cut {
        [], _ -> stop_turn(ports, config, next, completion.text)
        _, [] ->
          run_batches(ports, config, next, calls.plan(unique, config.tools))
        _, _ -> after_batch(ports, config, next, [])
      }
  }
}

fn run_batches(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  batches: List(List(ports.ToolCall)),
) -> #(domain.Outcome, State) {
  case batches {
    [] -> request(ports, config, state)
    [batch, ..rest] ->
      case ports.control() {
        domain.Continue -> execute_batch(ports, config, state, batch, rest)
        domain.PauseRequested -> #(domain.Paused, state)
        domain.StopRequested ->
          stop_remaining(ports, state, list.flatten(batches))
      }
  }
}

fn stop_remaining(
  ports: domain.Ports,
  state: State,
  remaining: List(ports.ToolCall),
) -> #(domain.Outcome, State) {
  case commit(ports, state, results_for(remaining, domain.aborted_text)) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) -> #(domain.Stopped, next)
  }
}

/// Mark every call that will start, then start them.
fn execute_batch(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  batch: List(ports.ToolCall),
  rest: List(List(ports.ToolCall)),
) -> #(domain.Outcome, State) {
  let effect = calls.effect_call(state.messages, config.tools)
  let runnable = calls.executable(batch, config.tools, effect)
  let markers = list.map(runnable, fn(call) { domain.Dispatched(call.id) })
  case commit(ports, state, markers) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(marked) -> {
      let reports = case runnable {
        [] -> []
        _ -> ports.execute(runnable)
      }
      let outcomes = calls.outcomes(batch, config.tools, effect, reports)
      case commit(ports, marked, outcomes) {
        Error(error) -> #(domain.JournalLost(error), marked)
        Ok(next) ->
          case list.any(outcomes, is_held) {
            True -> #(domain.WaitingForHuman, next)
            False -> after_batch(ports, config, next, rest)
          }
      }
    }
  }
}

fn is_held(entry: domain.Entry) -> Bool {
  case entry {
    domain.Held(_) -> True
    domain.Said(_) | domain.Dispatched(_) -> False
  }
}

/// Steering is read after every batch. It never lands between a call and its
/// result, so remaining batches are skipped first.
fn after_batch(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  rest: List(List(ports.ToolCall)),
) -> #(domain.Outcome, State) {
  case ports.steering() {
    [] -> run_batches(ports, config, state, rest)
    texts -> {
      let skipped = results_for(list.flatten(rest), domain.skipped_text)
      inject_and_request(ports, config, state, skipped, texts)
    }
  }
}

fn commit(
  ports: domain.Ports,
  state: State,
  batch: List(domain.Entry),
) -> Result(State, ports.PortError) {
  let stored = case batch {
    [] -> Ok(Nil)
    _ -> ports.record(list.length(state.entries), batch)
  }
  case stored {
    Ok(Nil) ->
      Ok(State(
        messages: list.append(state.messages, calls.messages(batch)),
        entries: list.append(state.entries, batch),
      ))
    Error(error) -> Error(error)
  }
}
