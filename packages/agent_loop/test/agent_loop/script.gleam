//// Recorded events, a scripted model and helpers for loop tests.

import agent_loop/compare_reports/handler
import agent_loop/domain
import agent_loop/ports
import agent_loop/support
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list

pub type Event {
  Completed(ports.Request)
  Called(ports.ReadRequest)
  Finished(ports.Outcome)
}

pub fn recording_ports(
  events: Subject(Event),
  complete: fn(ports.Request) -> Result(ports.Reply, ports.PortError),
  call_tool: fn(ports.ReadRequest) -> Result(String, ports.PortError),
  finish: fn(ports.Outcome) -> Result(Nil, ports.PortError),
) -> ports.Ports {
  ports.Ports(
    complete: fn(request) {
      process.send(events, Completed(request))
      complete(request)
    },
    call_tool: fn(read) {
      process.send(events, Called(read))
      call_tool(read)
    },
    finish: fn(outcome) {
      process.send(events, Finished(outcome))
      finish(outcome)
    },
  )
}

pub fn scripted_model(
  events: Subject(Event),
  replies: List(Result(ports.Reply, ports.PortError)),
) -> ports.Ports {
  recording_ports(
    events,
    fn(request: ports.Request) {
      case list.first(list.drop(replies, request.number - 1)) {
        Ok(reply) -> reply
        Error(Nil) -> Error(ports.Denied("no scripted reply"))
      }
    },
    reading_reports,
    fn(_) { Ok(Nil) },
  )
}

pub fn reading_reports(
  read: ports.ReadRequest,
) -> Result(String, ports.PortError) {
  case read.report {
    "report-a" -> Ok(support.report_text(support.report_a()))
    "report-b" -> Ok(support.report_text(support.report_b()))
    _ -> Error(ports.Denied("unknown report"))
  }
}

pub fn drain_events(events: Subject(Event)) -> List(Event) {
  drain_loop(events, [])
}

fn drain_loop(events: Subject(Event), collected: List(Event)) -> List(Event) {
  case process.receive(events, 0) {
    Ok(event) -> drain_loop(events, [event, ..collected])
    Error(Nil) -> list.reverse(collected)
  }
}

pub fn completed(events: List(Event)) -> List(ports.Request) {
  list.filter_map(events, fn(event) {
    case event {
      Completed(request) -> Ok(request)
      _ -> Error(Nil)
    }
  })
}

pub fn called(events: List(Event)) -> List(ports.ReadRequest) {
  list.filter_map(events, fn(event) {
    case event {
      Called(read) -> Ok(read)
      _ -> Error(Nil)
    }
  })
}

pub fn finished(events: List(Event)) -> List(ports.Outcome) {
  list.filter_map(events, fn(event) {
    case event {
      Finished(outcome) -> Ok(outcome)
      _ -> Error(Nil)
    }
  })
}

pub fn run(
  replies: List(Result(ports.Reply, ports.PortError)),
) -> #(Result(domain.Answer, handler.Failure), List(Event)) {
  run_with_limit(replies, domain.request_limit)
}

pub fn run_with_limit(
  replies: List(Result(ports.Reply, ports.PortError)),
  limit: Int,
) -> #(Result(domain.Answer, handler.Failure), List(Event)) {
  let events = process.new_subject()
  let model = scripted_model(events, replies)
  let result = handler.handle(model, support.task(), limit)
  #(result, drain_events(events))
}

pub fn both_reads(text: String) -> List(Result(ports.Reply, ports.PortError)) {
  [
    Ok(
      support.reply("I will read both.", [
        support.read_call("c1", support.report_a_name),
        support.read_call("c2", support.report_b_name),
      ]),
    ),
    Ok(support.reply(text, [])),
  ]
}

pub fn answer_or(
  result: Result(domain.Answer, handler.Failure),
) -> domain.Answer {
  let assert Ok(answer) = result
  answer
}

pub fn refusal(
  result: Result(domain.Answer, handler.Failure),
) -> domain.Refusal {
  let assert Error(handler.Refused(refusal)) = result
  refusal
}

pub fn assert_finish_failed(events: List(Event), refusal: domain.Refusal) {
  assert finished(events) == [ports.Failed(refusal)]
}

pub fn result_or_nil(result: Result(ports.Request, Nil)) -> ports.Request {
  let assert Ok(value) = result
  value
}

pub fn sessions_delta(answer: domain.Answer) -> domain.Delta {
  let assert Ok(delta) =
    list.find(answer.deltas, fn(delta) {
      case delta {
        domain.Changed(field: "sessions", ..) -> True
        _ -> False
      }
    })
  delta
}

pub fn with_delta(
  answer: domain.Answer,
  replacement: domain.Delta,
  target: domain.Delta,
) -> domain.Answer {
  domain.Answer(
    deltas: list.map(answer.deltas, fn(delta) {
      case delta == target {
        True -> replacement
        False -> delta
      }
    }),
    total_sessions_delta: answer.total_sessions_delta,
    draft: answer.draft,
  )
}

pub fn with_aggregate(
  answer: domain.Answer,
  aggregate: domain.Aggregate,
) -> domain.Answer {
  domain.Answer(
    deltas: answer.deltas,
    total_sessions_delta: aggregate,
    draft: answer.draft,
  )
}

pub fn tool_error_ports(
  events: Subject(Event),
  error: ports.PortError,
) -> ports.Ports {
  recording_ports(
    events,
    fn(_request) {
      Ok(
        support.reply("Read.", [support.read_call("c1", support.report_a_name)]),
      )
    },
    fn(_) { Error(error) },
    fn(_) { Ok(Nil) },
  )
}

pub fn finish_error_ports(
  events: Subject(Event),
  replies: List(Result(ports.Reply, ports.PortError)),
  error: ports.PortError,
) -> ports.Ports {
  recording_ports(
    events,
    fn(request: ports.Request) {
      case list.first(list.drop(replies, request.number - 1)) {
        Ok(reply) -> reply
        Error(Nil) -> Error(ports.Denied("no scripted reply"))
      }
    },
    reading_reports,
    fn(_) { Error(error) },
  )
}

pub fn refused_run(
  replies: List(Result(ports.Reply, ports.PortError)),
) -> domain.Refusal {
  let #(result, events) = run(replies)
  let refusal = refusal(result)
  assert_finish_failed(events, refusal)
  refusal
}

/// Only the value moves. The difference still agrees with the percent and with
/// the aggregate, so no other rule can catch the error.
pub fn wrong_difference(answer: domain.Answer) -> domain.Answer {
  let target = sessions_delta(answer)
  let assert domain.Changed(
    store:,
    field:,
    before:,
    after:,
    difference:,
    percent:,
  ) = target
  let replacement =
    domain.Changed(
      store:,
      field:,
      before:,
      after: domain.Citation(..after, value: after.value + 1),
      difference:,
      percent:,
    )
  with_delta(answer, replacement, target)
}

pub fn wrong_percent(answer: domain.Answer) -> domain.Answer {
  let target = sessions_delta(answer)
  let assert domain.Changed(
    store:,
    field:,
    before:,
    after:,
    difference:,
    percent:,
  ) = target
  let replacement =
    domain.Changed(
      store:,
      field:,
      before:,
      after:,
      difference:,
      percent: percent +. 1.0,
    )
  with_delta(answer, replacement, target)
}

/// Only the value moves, for the same reason as in `wrong_difference`.
pub fn wrong_aggregate_difference(answer: domain.Answer) -> domain.Answer {
  let aggregate = answer.total_sessions_delta
  with_aggregate(
    answer,
    domain.Aggregate(
      value_a: aggregate.value_a,
      value_b: aggregate.value_b + 1,
      difference: aggregate.difference,
      percent: aggregate.percent,
    ),
  )
}

pub fn wrong_aggregate_percent(answer: domain.Answer) -> domain.Answer {
  let aggregate = answer.total_sessions_delta
  with_aggregate(
    answer,
    domain.Aggregate(
      value_a: aggregate.value_a,
      value_b: aggregate.value_b,
      difference: aggregate.difference,
      percent: aggregate.percent +. 1.0,
    ),
  )
}

pub fn disagreeing_delta(answer: domain.Answer) -> domain.Answer {
  let target = sessions_delta(answer)
  let assert domain.Changed(store:, field:, before:, ..) = target
  let replacement =
    domain.Changed(
      store:,
      field:,
      before:,
      after: domain.Citation(
        report: support.report_b_name,
        pointer: "/rows/4/sessions",
        value: before.value + 1,
      ),
      difference: 1,
      percent: 1.0 /. int.to_float(before.value) *. 100.0,
    )
  with_delta(answer, replacement, target)
}
