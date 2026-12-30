//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// One turn: journal first, then the effect; pair every call with one result.

import agent_loop/ports
import agent_loop/run_turn/calls
import agent_loop/run_turn/domain
import agent_loop/run_turn/output_budget
import agent_loop/run_turn/repeats
import agent_loop/run_turn/tool_search
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set

type State {
  State(
    messages: List(ports.Message),
    entries: List(domain.Entry),
    reads: repeats.History,
    catalog: tool_search.Catalog,
  )
}

/// Start a new turn or continue a saved transcript with the same call.
/// `entries` is the journal of one turn: `request_limit` counts its answers.
pub fn run(
  ports: domain.Ports,
  config: domain.Config,
  entries: List(domain.Entry),
) -> domain.RunResult {
  let initial = tool_search.new(config.tools)
  let catalog = tool_search.record(initial, entries)
  let reads = repeats.restore(entries, config.tools, initial.search)
  let state =
    State(messages: calls.messages(entries), entries:, reads:, catalog:)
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
        None -> run_batches(ports, config, state, [])
      }
    pending -> resume(ports, config, state, pending)
  }
}

/// Look up a recorded call before corrections. Never rerun an unknown call.
fn resume(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  pending: List(ports.ToolCall),
) -> #(domain.Outcome, State) {
  let started = calls.started(state.entries)
  let offered = state.catalog.offered
  // Only a call that was started before, held or not, has a record to look up.
  // A new one keeps its place, and a correction may still skip it.
  let marked = calls.dispatched(state.entries)
  let keyed = ports.resume_keyed
  let ports = calls.with_recovery(ports, marked, started)
  let #(recorded, others) =
    list.partition(pending, fn(call) {
      set.contains(marked, call.id) && calls.is_recorded(offered, call, keyed)
    })
  // Dropping a keyed tool does not make a held dispatch a fresh call.
  let #(unknown, unstarted) =
    list.partition(others, fn(call) {
      list.contains(started, call.id)
      || {
        set.contains(marked, call.id)
        && { call.name == "bash" || domain.matches_keyed(keyed, call) }
      }
    })
  // The calls of a reply are a queue: nothing runs after an unknown outcome.
  let #(skipped, unstarted) = case unknown {
    [] -> #([], unstarted)
    _ -> #(unstarted, [])
  }
  let batch =
    list.append(
      results_for(unknown, domain.unknown_outcome_text),
      results_for(skipped, domain.not_run_text),
    )
  case commit(ports, state, batch, []) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) ->
      case recorded {
        [] -> run_batches(ports, config, next, calls.plan(unstarted, offered))
        [first, ..more] -> {
          let rest = calls.plan(list.append(more, unstarted), offered)
          use <- with_control(ports, next, [[first], ..rest])
          execute_batch(ports, config, next, [first], rest)
        }
      }
  }
}

fn results_for(
  made: List(ports.ToolCall),
  content: String,
) -> List(domain.Entry) {
  list.map(made, fn(call) {
    domain.Said(ports.ToolResult(call.id, content, None))
  })
}

/// The model replied without calls. Queued input opens the next request;
/// otherwise the turn is finished.
fn stop_turn(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  text: String,
) -> #(domain.Outcome, State) {
  case ports.steering() {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok([]) -> #(domain.Finished(text), state)
    Ok(corrections) -> inject_and_request(ports, config, state, [], corrections)
  }
}

fn inject_and_request(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  batches: List(List(ports.ToolCall)),
  corrections: List(#(Int, String)),
) -> #(domain.Outcome, State) {
  use <- with_control(ports, state, batches)
  let skipped = results_for(list.flatten(batches), domain.skipped_text)
  case commit(ports, state, skipped, corrections) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) -> request(ports, config, next)
  }
}

fn request(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
) -> #(domain.Outcome, State) {
  use <- with_control(ports, state, [])
  let number = 1 + calls.assistant_count(state.messages)
  case number > config.request_limit {
    True -> #(domain.Failed(domain.TooManyRequests), state)
    False -> send_request(ports, config, state, number)
  }
}

fn send_request(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  number: Int,
) -> #(domain.Outcome, State) {
  let visible = domain.Config(..config, tools: state.catalog.next)
  let repeated_reads = state.reads.repeated
  let messages = repeats.for_model(calls.paired(state.messages), repeated_reads)
  let request =
    domain.ModelRequest(
      number: number,
      messages:,
      repeated_reads:,
      tools: visible.tools,
      max_output_tokens: output_budget.max_output_tokens(visible, messages),
    )
  case ports.complete(request) {
    Error(ports.Unavailable) -> #(domain.Failed(domain.ModelUnavailable), state)
    Error(ports.Denied("budget_exhausted" as code))
    | Error(ports.Denied("turn_limit_reached" as code))
    | Error(ports.Denied("person_limit_reached" as code))
    | Error(ports.Denied("team_limit_reached" as code))
    | Error(ports.Denied("key_limit_reached" as code)) -> #(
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
    Ok(completion) ->
      case completion.finish, completion.tool_calls {
        domain.Length, [] -> ask_again(ports, config, state, completion.text)
        domain.Length, [_, ..] | domain.Stop, _ | domain.ToolUse, _ ->
          dispatch(ports, config, state, completion)
      }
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
      case commit(ports, state, batch, []) {
        Error(error) -> #(domain.JournalLost(error), state)
        Ok(next) -> run_batches(ports, config, next, [])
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
  case commit(ports, state, [reply, ..cut], []) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(next) ->
      case unique, cut {
        [], _ -> stop_turn(ports, config, next, completion.text)
        _, [] ->
          run_batches(
            ports,
            config,
            next,
            calls.plan(unique, next.catalog.offered),
          )
        _, _ -> run_batches(ports, config, next, [])
      }
  }
}

fn with_control(
  ports: domain.Ports,
  state: State,
  batches: List(List(ports.ToolCall)),
  proceed: fn() -> #(domain.Outcome, State),
) -> #(domain.Outcome, State) {
  case ports.control() {
    domain.StopRequested -> stop_remaining(ports, state, list.flatten(batches))
    domain.PauseRequested -> #(domain.Paused, state)
    domain.Continue -> proceed()
  }
}

/// A poll can outlive the control decision that allowed it. Finish mode
/// skips the poll while calls remain, so the first check still applies.
fn run_batches(
  ports: domain.Ports,
  config: domain.Config,
  state: State,
  batches: List(List(ports.ToolCall)),
) -> #(domain.Outcome, State) {
  use <- with_control(ports, state, batches)
  case batches {
    [batch, ..rest] if ports.steer_policy == domain.FinishBatches ->
      execute_batch(ports, config, state, batch, rest)
    _ ->
      case ports.steering(), batches {
        Error(error), _ -> #(domain.JournalLost(error), state)
        Ok([]), [] -> request(ports, config, state)
        Ok([]), [batch, ..rest] -> {
          use <- with_control(ports, state, batches)
          execute_batch(ports, config, state, batch, rest)
        }
        Ok(corrections), _ ->
          inject_and_request(ports, config, state, batches, corrections)
      }
  }
}

fn stop_remaining(
  ports: domain.Ports,
  state: State,
  remaining: List(ports.ToolCall),
) -> #(domain.Outcome, State) {
  let aborted = results_for(remaining, domain.aborted_text)
  case commit(ports, state, aborted, []) {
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
  let offered = state.catalog.offered
  let runnable = calls.executable(batch, offered)
  // A recorded call that is looked up has its mark already.
  let started = calls.started(state.entries)
  let markers =
    list.filter_map(runnable, fn(call) {
      case list.contains(started, call.id) {
        True -> Error(Nil)
        False -> Ok(domain.Dispatched(call.id))
      }
    })
  case commit(ports, state, markers, []) {
    Error(error) -> #(domain.JournalLost(error), state)
    Ok(marked) -> {
      let reports =
        tool_search.execute(
          state.catalog,
          config.tools,
          runnable,
          ports.execute,
        )
      let outcomes = calls.outcomes(batch, offered, reports)
      // One write with the failure, so no restart can run what follows it.
      let #(outcomes, rest) = case calls.stops_queue(batch, offered, reports) {
        False -> #(outcomes, rest)
        True -> {
          let skipped = results_for(list.flatten(rest), domain.not_run_text)
          #(list.append(outcomes, skipped), [])
        }
      }
      case commit(ports, marked, outcomes, []) {
        Error(error) -> #(domain.JournalLost(error), marked)
        Ok(next) ->
          case list.any(outcomes, domain.is_held) {
            True -> #(domain.WaitingForHuman, next)
            False -> run_batches(ports, config, next, rest)
          }
      }
    }
  }
}

fn commit(
  ports: domain.Ports,
  state: State,
  entries: List(domain.Entry),
  corrections: List(#(Int, String)),
) -> Result(State, ports.PortError) {
  case entries, corrections {
    [], [] -> Ok(state)
    _, _ -> {
      let position = list.length(state.entries)
      use Nil <- result.try(ports.record(position, entries, corrections))
      let batch = case corrections {
        [] -> entries
        _ -> {
          let users =
            list.map(corrections, fn(message) {
              domain.Said(ports.User(message.1))
            })
          list.append(entries, users)
        }
      }
      Ok(State(
        messages: list.append(state.messages, calls.messages(batch)),
        entries: list.append(state.entries, batch),
        reads: list.fold(batch, state.reads, repeats.observe),
        catalog: tool_search.record(state.catalog, batch),
      ))
    }
  }
}
