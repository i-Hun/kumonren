//// Join the ordered history with the original paid answers. The answer is
//// an input, never the normalized assistant event that it must reproduce.

import agent_loop
import delegation
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history.{type Batch, CallStarted, ModelReply, Said, ToolResult}
import hub/answer_note
import hub/context_retry
import hub/model_receipt
import hub/replay/divergence.{type Divergence, Divergence}
import hub/replay/ending
import hub/replay/input
import hub/replay/opening_notes
import hub/replay/run.{type Step, Ask, Execute, Save}
import hub/session_summary
import hub/steps
import models
import pog
import sessions

/// A paid answer that was saved. `key` is the request id, `output` the text as
/// the provider adapter wrote it.
pub type Reply {
  Reply(key: String, model: String, output: String)
}

/// Read terminal state first: once done or stopped, the turn accepts no
/// further journal writes. No hub startup, reservation or claim is needed.
pub fn saved(
  database: pog.Connection,
  turn_id: String,
) -> Result(run.Outcome, Divergence) {
  use terminal <- result.try(
    sessions.read_turn(database, turn_id:)
    |> result.replace_error(Divergence(0, divergence.TurnNotRead)),
  )
  use batches <- result.try(
    history.read_batches(database, turn_id:)
    |> result.replace_error(Divergence(0, divergence.JournalNotRead)),
  )
  use events <- result.try(
    model_receipt.journal(database, turn_id)
    |> result.replace_error(Divergence(0, divergence.SendsNotRead)),
  )
  let answers = models.postgres(database)
  let sent = model_receipt.sends(events, turn_id)
  let places =
    list.filter_map(sent, fn(row) {
      steps.code(row.event, "request_id")
      |> option.map(context_retry.series)
      |> option.to_result(Nil)
    })
  use replies <- result.try(
    list.try_map(sent, fn(row) {
      let missing = Error(Divergence(row.sequence, divergence.NoPaidAnswer))
      case steps.code(row.event, "request_id") {
        Some(id) -> {
          // Replay the tool report, not a second model reply.
          use <- bool.lazy_guard(string.starts_with(id, "consult/"), fn() {
            case delegation.consulted(database, turn_id, id) {
              Ok(True) -> Ok([])
              Ok(False) | Error(_) -> missing
            }
          })
          let #(base, number) = context_retry.series(id)
          // The engine had the receipt of a session summary, not its answer.
          let summary = string.starts_with(base, turn_id <> "/summary--")
          use <- bool.lazy_guard(summary, fn() {
            case session_summary.accounted(database, turn_id, base, id) {
              True -> Ok([])
              False -> missing
            }
          })
          case answers.find(id) {
            Ok(Some(answer)) -> {
              let logical = context_retry.logical_id(base)
              use <- bool.lazy_guard(
                models.overflow_bytes(answer) != None,
                fn() {
                  let next = context_retry.replacement(base)
                  case list.any(places, fn(other) { Some(other.0) == next }) {
                    True -> Ok([])
                    False -> missing
                  }
                },
              )
              case number {
                0 -> {
                  let wrong = Divergence(row.sequence, divergence.OtherAnswer)
                  use primary <- result.map(
                    model_receipt.primary(
                      events,
                      #(base, id),
                      model_receipt.passed_over(database, base),
                      #(answer.route, answer.model),
                    )
                    |> result.replace_error(wrong),
                  )
                  [Reply(logical, primary, answer.output)]
                }
                _ -> Ok([Reply(logical, answer.model, answer.output)])
              }
            }
            // A later id of the same series took the place of this send.
            Ok(None) ->
              case
                list.any(places, fn(other) {
                  other.0 == base
                  && number != 0
                  && { other.1 == 0 || other.1 > number }
                })
              {
                True -> Ok([])
                False -> missing
              }
            Error(_) -> missing
          }
        }
        None -> missing
      }
    }),
  )
  use lines <- result.try(
    answer_note.lines(database, turn_id)
    |> result.replace_error(Divergence(0, divergence.NotesNotRead)),
  )
  let terminal = answer_note.as_the_engine_ended(terminal, lines)
  check(turn_id, batches, list.flatten(replies), terminal)
}

/// Runs the loop again over the saved batches and answers. It reads no database
/// and sends nothing.
pub fn check(
  turn_id: String,
  batches: List(Batch),
  replies: List(Reply),
  terminal: sessions.State,
) -> Result(run.Outcome, Divergence) {
  use <- bool.guard(
    terminal != sessions.Stopped && !ending.done(terminal),
    Error(Divergence(0, divergence.TurnNotEnded)),
  )
  let invalid = Error(Divergence(0, divergence.NoOpening))
  case batches {
    [
      history.Batch(
        meta,
        [Said(history.System(system)), Said(history.User(user)), ..notes],
      ),
      ..rest
    ] ->
      case input.read_for_replay(meta) {
        Ok(input.Opening(model, reports, config, worktree)) -> {
          use notes <- result.try(
            opening_notes.messages(notes, worktree)
            |> result.replace_error(Divergence(0, divergence.NoOpening)),
          )
          let opening = [
            agent_loop.system_message(system),
            agent_loop.user_message(user),
            ..notes
          ]
          let search = agent_loop.tool_catalog(config.tools).search
          let source = Source(turn_id <> "/model-", model, terminal, search)
          use steps <- result.try(compile(source, rest, replies, [], 1, []))
          run.verify(opening, config, reports, steps, terminal)
        }
        Ok(input.Completion(..))
        | Ok(input.Reports(_))
        | Ok(input.Record)
        | Error(_) -> invalid
      }
    _ -> invalid
  }
}

type Source {
  Source(
    prefix: String,
    model: String,
    terminal: sessions.State,
    search: Option(String),
  )
}

fn compile(
  source: Source,
  batches: List(Batch),
  replies: List(Reply),
  calls: List(agent_loop.ToolCall),
  step: Int,
  acc: List(Step),
) -> Result(List(Step), Divergence) {
  case batches, replies {
    [], [] -> Ok(list.reverse(acc))
    [], _ -> Error(Divergence(step, divergence.AnswerLeft))
    [batch, ..rest], _ -> {
      let invalid = Error(Divergence(step, divergence.UnknownBatch))
      case input.read_for_replay(batch.replay) {
        Ok(input.Completion(number, maximum, finish)) ->
          case batch.events, replies {
            [Said(ModelReply(tool_calls: normalized, ..)), ..], [reply, ..more]
            -> {
              let key = source.prefix <> int.to_string(number)
              use <- bool.guard(
                reply.key != key || reply.model != source.model,
                Error(Divergence(step, divergence.OtherAnswer)),
              )
              use completion <- result.try(
                json.parse(reply.output, completion_decoder(finish))
                |> result.replace_error(Divergence(
                  step,
                  divergence.AnswerNotDecoded,
                )),
              )
              use write <- result.try(save(batch.events, step + 1))
              let next = [write, Ask(number, maximum, completion), ..acc]
              compile(
                source,
                rest,
                more,
                list.map(normalized, call),
                step + 2,
                next,
              )
            }
            _, [] -> Error(Divergence(step, divergence.NoAnswerLeft))
            _, _ -> invalid
          }
        Ok(input.Record) ->
          case batch.events {
            [CallStarted(_), ..] -> {
              use started <- result.try(
                list.try_map(batch.events, fn(event) {
                  case event {
                    CallStarted(id) ->
                      list.find(calls, fn(call) { call.id == id })
                      |> result.replace_error(Divergence(
                        step,
                        divergence.UnknownCall,
                      ))
                    Said(_) | history.Compacted(_) | history.CallHeld(_) ->
                      Error(Divergence(step, divergence.MixedBatch))
                  }
                }),
              )
              let markers =
                Save(
                  list.map(started, fn(c) { agent_loop.dispatched(c.id) }),
                  [],
                )
              // Local searches have marks and results, but no executor report.
              let started =
                list.filter(started, fn(call) {
                  Some(call.name) != source.search
                })
              use <- bool.lazy_guard(started == [], fn() {
                compile(source, rest, replies, calls, step + 1, [markers, ..acc])
              })
              case rest {
                [] if source.terminal == sessions.Stopped ->
                  compile(source, [], replies, calls, step + 2, [
                    Execute(started, []),
                    markers,
                    ..acc
                  ])
                [results, ..after] -> {
                  use reports <- result.try(tool_reports(
                    started,
                    results,
                    step + 1,
                  ))
                  use write <- result.try(save(results.events, step + 2))
                  let next = [write, Execute(started, reports), markers, ..acc]
                  compile(source, after, replies, calls, step + 3, next)
                }
                [] -> Error(Divergence(step + 1, divergence.NoToolOutcomes))
              }
            }
            // Refusals and skipped calls run no tool. A correction may follow
            // skipped results in this same write, or be the entire batch.
            [Said(ToolResult(..)), ..] | [Said(history.User(_)), ..] -> {
              use write <- result.try(save(batch.events, step))
              compile(source, rest, replies, calls, step + 1, [write, ..acc])
            }
            [Said(history.System(_)), ..]
            | [Said(ModelReply(..)), ..]
            | [history.Compacted(_), ..]
            | [history.CallHeld(_), ..]
            | [] -> invalid
          }
        Ok(input.Opening(..)) | Ok(input.Reports(_)) | Error(_) -> invalid
      }
    }
  }
}

fn call(saved: history.ToolCall) -> agent_loop.ToolCall {
  agent_loop.tool_call(
    id: saved.id,
    name: saved.name,
    arguments: saved.arguments,
  )
}

fn save(events: List(history.Event), step: Int) -> Result(Step, Divergence) {
  use messages <- result.map(
    list.try_map(events, fn(event) {
      case event {
        Said(ModelReply(text, reasoning, calls)) ->
          Ok(agent_loop.assistant_message(
            text,
            reasoning,
            list.map(calls, call),
          ))
        Said(ToolResult(id, text, image)) ->
          Ok(agent_loop.tool_result_message(id, text, image))
        Said(history.User(text)) -> Ok(agent_loop.user_message(text))
        Said(history.System(_))
        | history.Compacted(_)
        | CallStarted(_)
        | history.CallHeld(_) ->
          Error(Divergence(step, divergence.UnknownEvent))
      }
    }),
  )
  Save(list.map(messages, agent_loop.said), messages)
}

fn tool_reports(
  calls: List(agent_loop.ToolCall),
  batch: Batch,
  step: Int,
) -> Result(List(agent_loop.ToolReport), Divergence) {
  let invalid = Divergence(step, divergence.OtherReports)
  case input.read_for_replay(batch.replay) {
    Ok(input.Reports(reports)) -> {
      let ids = list.map(calls, fn(call) { call.id })
      use <- bool.guard(
        ids != list.map(reports, fn(report) { report.call_id }),
        Error(invalid),
      )
      use report <- list.try_map(reports)
      let found =
        list.find_map(batch.events, fn(event) {
          case event {
            Said(ToolResult(id, text, image)) if id == report.call_id ->
              Ok(#(text, image))
            Said(ToolResult(..))
            | Said(history.System(_))
            | Said(history.User(_))
            | Said(ModelReply(..))
            | history.Compacted(_)
            | CallStarted(_)
            | history.CallHeld(_) -> Error(Nil)
          }
        })
      case found, report.outcome {
        Ok(#(text, None)), "returned" ->
          Ok(agent_loop.returned(report.call_id, text))
        Ok(#(text, Some(image))), "returned" ->
          Ok(agent_loop.showed(report.call_id, text, image))
        Ok(#(text, None)), "errored" ->
          Ok(agent_loop.errored(report.call_id, text))
        Ok(_), "aborted" -> Ok(agent_loop.aborted(report.call_id))
        _, _ -> Error(invalid)
      }
    }
    Ok(input.Opening(..))
    | Ok(input.Completion(..))
    | Ok(input.Record)
    | Error(_) -> Error(invalid)
  }
}

fn completion_decoder(
  finish: agent_loop.Finish,
) -> decode.Decoder(agent_loop.Completion) {
  let raw = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    decode.success(agent_loop.tool_call(id:, name:, arguments:))
  }
  use text <- decode.field("content", decode.string)
  use reasoning <- decode.field("reasoning", decode.string)
  use calls <- decode.field("tool_calls", decode.list(raw))
  decode.success(agent_loop.completion(text, reasoning, calls, finish))
}
