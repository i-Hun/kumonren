//// Adapter of the provider port for the providers with a format of their own.
//// The reply is always asked for as a stream, whether or not somebody watches
//// the text: a long one would otherwise run into the time limits on the way.
//// A request is sent once more only when the provider did not take back what its
//// model had thought: nothing was made of the first one then.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/http/request.{type Request}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import models/complete/body
import models/complete/kept
import models/complete/reply.{type Reply, Reply}
import models/complete/sse
import models/domain
import models/input
import models/outbound
import models/ports

/// A request body, and what stands in it before the reply.
pub type Encoded {
  Encoded(body: String, before: kept.Before)
}

/// What came of a reply once it said that it ended.
pub type Ended {
  Ended(
    model: String,
    parts: List(kept.Part),
    finish: reply.Finish,
    usage: reply.Usage,
  )
}

/// How one provider is asked and how its events are read.
pub type Format(reader) {
  Format(
    /// Below the address, which goes up to the version.
    path: String,
    /// Those that carry the key.
    headers: fn(String) -> List(#(String, String)),
    /// The word of the setting and the one for the provider.
    efforts: List(#(String, String)),
    /// The request, how hard to think and who is asked: what another one wrote
    /// while thinking is not for this one.
    encode: fn(ports.Request, input.Input, String, String) ->
      Result(Encoded, body.MissingImage),
    reader: reader,
    /// Takes the data of one event and gives the text in it for a person.
    take: fn(reader, BitArray) -> Result(#(reader, String), domain.Failure),
    /// The model that answers, "" until the reply names it.
    model: fn(reader) -> String,
    ended: fn(reader) -> Result(Ended, domain.Failure),
    /// Whether the body of a refusal says that the input is too long.
    too_long: fn(BitArray) -> Bool,
  )
}

/// The first text is shown at once, more of it not more often than this.
const show_every_ms = 500

/// The last event of a reply may repeat all of the reply, and of the request
/// its instructions and tools.
const line_limit = 8_000_000

/// Many events are far longer than the piece of text in them.
const stream_limit = 64_000_000

/// A checked address and key. Nothing is sent, so a wrong key shows only later.
pub fn provider(
  format: Format(reader),
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
  effort effort: String,
) -> Result(ports.Provider, outbound.Invalid) {
  use target <- result.try(outbound.request(
    url:,
    key:,
    timeout_ms:,
    path: format.path,
  ))
  use effort <- result.map(case effort {
    "" -> Ok("")
    _ ->
      list.key_find(format.efforts, effort)
      |> result.replace_error(outbound.InvalidEffort)
  })
  let headers =
    list.filter(target.headers, fn(header) { header.0 != "authorization" })
    |> list.append(format.headers(key))
  let target = request.Request(..target, headers:)
  let who = url <> "\n" <> key <> "\n"
  ports.Provider(send: fn(wanted: ports.Request) {
    let asked = input.content(wanted.input)
    let send = fn(asked) {
      use encoded <- result.try(
        format.encode(wanted, asked, effort, who <> wanted.route)
        |> result.replace_error(domain.Unusable("unknown_image")),
      )
      use ended <- result.map(post(
        format,
        target,
        encoded.body,
        timeout_ms,
        wanted,
      ))
      whole(ended, encoded.before, wanted.route)
    }
    let bare = without_thoughts(asked)
    let sent = send(asked)
    let refused = sent == Error(domain.Refused(400, domain.NotAsked))
    case refused && bare != asked {
      True -> send(bare)
      False -> sent
    }
    |> result.map_error(ports.Interrupted)
    |> result.map(reply.answer(_, asked.tools))
  })
}

fn without_thoughts(asked: input.Input) -> input.Input {
  let messages = {
    use message <- list.map(asked.messages)
    case message {
      input.Assistant(reasoning:, ..) as said ->
        case kept.is_kept(reasoning) {
          True -> input.Assistant(..said, reasoning: "")
          False -> said
        }
      input.Text(..) | input.ToolResult(..) -> message
    }
  }
  input.Input(..asked, messages:)
}

fn whole(ended: Ended, before: kept.Before, route: String) -> Reply {
  let Ended(model:, parts:, finish:, usage:) = ended
  // What came before the provider declined is no part of an answer.
  let parts = case finish {
    reply.Declined -> []
    reply.Pending | reply.Stopped | reply.Cut -> parts
  }
  let texts =
    list.filter_map(parts, fn(part) {
      case part {
        kept.Wrote(text:, ..) -> Ok(text)
        kept.Thought(_) | kept.Called(_) -> Error(Nil)
      }
    })
  let calls =
    list.filter_map(parts, fn(part) {
      case part {
        kept.Called(call) -> Ok(call)
        kept.Thought(_) | kept.Wrote(..) -> Error(Nil)
      }
    })
  Reply(
    model: case is_model(model, route) {
      True -> route
      False -> model
    },
    content: string.concat(texts),
    reasoning: case parts {
      [] -> ""
      _ -> kept.write(before, parts)
    },
    calls:,
    finish:,
    input_tokens: usage.input_tokens,
    output_tokens: usage.output_tokens,
    cache: usage.cache,
  )
}

/// A name without a date stands for the newest model of this name, and the
/// reply then tells the date, as in `-20260115` or `-2026-01-15`.
fn is_model(named: String, asked: String) -> Bool {
  let dated = fn() {
    let date = string.drop_start(named, string.length(asked))
    let digits = string.replace(date, "-", "")
    string.starts_with(named, asked <> "-")
    && string.length(digits) == 8
    && list.all(string.to_graphemes(digits), string.contains("0123456789", _))
  }
  named == asked || dated()
}

type Taking(reader) {
  Taking(
    reader: reader,
    lines: sse.Lines,
    bytes: Int,
    /// Text that nobody saw yet.
    hidden: String,
    shown_ms: Option(Int),
    /// Who sees the text. After the first text that could not be shown nobody
    /// does, but the answer is paid and is read to its end.
    show: Option(fn(String) -> Result(Nil, ports.NotShown)),
    failure: Option(domain.Failure),
  )
}

fn post(
  format: Format(reader),
  target: Request(String),
  text: String,
  timeout_ms: Int,
  wanted: ports.Request,
) -> Result(Ended, domain.Failure) {
  let start =
    Taking(
      reader: format.reader,
      lines: sse.new(line_limit),
      bytes: 0,
      hidden: "",
      shown_ms: None,
      show: wanted.show,
      failure: None,
    )
  use answered <- result.try(
    ffi.http_post_stream(
      url: outbound.address(target),
      headers: target.headers,
      content_type: "application/json",
      body: bit_array.from_string(text),
      timeout_ms:,
      from: start,
      with: fn(taking, headers, bytes) {
        take(format, wanted.route, taking, headers, bytes)
      },
    )
    |> result.map_error(outbound.failure),
  )
  case answered {
    ffi.HttpWhole(#(status, _, body) as refusal) ->
      case status == 400 && format.too_long(body) {
        True -> Error(domain.ContextOverflow)
        False -> Error(outbound.refusal(refusal))
      }
    ffi.HttpStreamed(Taking(failure: Some(failure), ..)) -> Error(failure)
    ffi.HttpStreamed(Taking(failure: None, ..) as taking) -> {
      use ended <- result.try(format.ended(taking.reader))
      use <- bool.guard(
        size(ended.parts) > reply.byte_limit,
        Error(domain.Lost("reply_too_large")),
      )
      show(format, wanted.route, taking, None)
      Ok(ended)
    }
  }
}

fn size(parts: List(kept.Part)) -> Int {
  use total, part <- list.fold(parts, 0)
  total
  + case part {
    kept.Thought(block:) -> string.code_unit_size(json.to_string(block))
    kept.Wrote(text:, ..) -> string.code_unit_size(text)
    kept.Called(call) -> string.code_unit_size(call.arguments)
  }
}

fn take(
  format: Format(reader),
  route: String,
  taking: Taking(reader),
  headers: List(#(String, String)),
  bytes: BitArray,
) -> Taking(reader) {
  use <- bool.guard(taking.failure != None, taking)
  let fail = fn(code) { Taking(..taking, failure: Some(domain.Lost(code))) }
  let total = taking.bytes + bit_array.byte_size(bytes)
  use <- bool.lazy_guard(!sse.is_event_stream(headers), fn() {
    fail("invalid_reply")
  })
  use <- bool.lazy_guard(total > stream_limit, fn() { fail("reply_too_large") })
  case sse.push(taking.lines, bytes) {
    Error(sse.TooLong) -> fail("reply_too_large")
    Ok(#(lines, events)) -> {
      let read =
        list.try_fold(events, #(taking.reader, ""), fn(read, event) {
          // Some gateways close every stream like this.
          use <- bool.guard(is_done(event), Ok(read))
          use #(reader, text) <- result.map(format.take(read.0, event))
          #(reader, read.1 <> text)
        })
      case read {
        Error(failure) -> Taking(..taking, failure: Some(failure))
        Ok(#(reader, text)) -> {
          let hidden = taking.hidden <> text
          Taking(..taking, reader:, lines:, bytes: total, hidden:)
          |> show(format, route, _, Some(ffi.monotonic_ms()))
        }
      }
    }
  }
}

fn is_done(event: BitArray) -> Bool {
  bit_array.byte_size(event) < 10
  && result.map(bit_array.to_string(event), string.trim) == Ok("[DONE]")
}

/// Without a time it is the last text. That of another model is never shown.
fn show(
  format: Format(reader),
  route: String,
  taking: Taking(reader),
  now_ms: Option(Int),
) -> Taking(reader) {
  let due = case now_ms, taking.shown_ms {
    Some(now), Some(at) -> now - at >= show_every_ms
    None, _ | _, None -> True
  }
  let trusted = is_model(format.model(taking.reader), route)
  case taking.show, taking.hidden {
    Some(show), text if text != "" && due && trusted -> {
      let show = case show(text) {
        Ok(Nil) -> taking.show
        Error(ports.NotShown) -> None
      }
      Taking(..taking, hidden: "", shown_ms: now_ms, show:)
    }
    _, _ -> taking
  }
}
