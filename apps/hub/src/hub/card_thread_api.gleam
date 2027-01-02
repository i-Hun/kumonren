//// A member posts the result of a card of their team and the files that they
//// chose to a thread destination of that team. One attempt, while they wait:
//// nothing is queued and nothing goes anywhere else.

import audit
import files
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/access
import hub/card_files
import hub/context.{type Context, type Mattermost}
import hub/file_api
import hub/mattermost/log
import hub/mattermost/outbox
import hub/mattermost/recipient
import hub/record
import hub/reply
import hub/team_board/refusal
import hub/team_board/shared.{type Board}
import hub/thread_destination
import mattermost
import mattermost_rooms as rooms
import people.{type Person}
import wisp.{type Request, type Response}

/// Why the rest was not sent.
type Stopped {
  Denied
  ChatFailed
  Unchecked
}

/// What a post is made of.
type Post {
  Post(
    bot: Mattermost,
    address: String,
    parts: List(String),
    files: List(files.Whole),
  )
}

pub fn post(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team, task_id] -> {
      use <- access.require_member(context, person, team)
      use body <- wisp.require_json(request)
      let decoder = {
        use destination <- decode.field("destination", decode.string)
        use chosen <- decode.field("files", decode.list(decode.string))
        decode.success(#(destination, chosen))
      }
      case decode.run(body, decoder) {
        Error(_) -> reply.problem("invalid_body", 422)
        Ok(#(destination, chosen)) -> {
          let board = shared.new(context, team, audit.Person(person.id))
          case prepare(board, person, team, task_id, destination, chosen:) {
            Error(response) -> response
            Ok(post) ->
              answered(context, person, team, task_id, destination, post)
          }
        }
      }
    }
    _ -> wisp.not_found()
  }
}

/// Everything is read and checked before the first call of the chat.
fn prepare(
  board: Board,
  person: Person,
  team: String,
  task_id: String,
  destination_id: String,
  chosen chosen: List(String),
) -> Result(Post, Response) {
  let context = board.context
  use task <- result.try(
    shared.get(board, task_id) |> result.map_error(refusal.refused),
  )
  use destination <- result.try(
    case
      thread_destination.allowed(
        context,
        person_id: person.id,
        team:,
        id: destination_id,
      )
    {
      Ok(Some(found)) -> Ok(found)
      Ok(None) -> Error(reply.problem("destination_denied", 409))
      Error(_) -> Error(reply.problem("try_again", 503))
    },
  )
  use bot <- result.try(
    list.find(context.chats, fn(bot) {
      mattermost.conversation(bot.api.surface) == destination.surface
    })
    |> result.replace_error(reply.problem("no_chat", 409)),
  )
  use attempts <- result.try(
    shared.attempts(board, task_id) |> result.map_error(refusal.refused),
  )
  use said <- result.try(case list.last(attempts) {
    Ok(attempt) ->
      option.to_result(attempt.result, reply.problem("no_result", 409))
    Error(Nil) -> Error(reply.problem("no_result", 409))
  })
  use found <- result.map(
    list.try_map(list.unique(chosen), read(context, task_id, _)),
  )
  let surface = bot.api.surface
  let language = recipient.of(context.database, person.id).language
  let parts =
    outbox.answer_parts(
      surface,
      language,
      prefix: mattermost.code_block(surface, task.title) <> "\n",
      answer: said,
      suffix: "",
    )
  Post(
    bot:,
    address: rooms.address(destination.room, destination.root),
    parts:,
    files: found,
  )
}

/// A file of this card only.
fn read(
  context: Context,
  task_id: String,
  file_id: String,
) -> Result(files.Whole, Response) {
  let found =
    files.read(
      context.database,
      context.bucket,
      session_id: card_files.key(task_id),
      file_id:,
    )
  case found {
    Ok(Some(file)) -> Ok(file)
    Ok(None) -> Error(reply.problem("unknown_file", 404))
    Error(refusal) -> Error(file_api.refused(refusal))
  }
}

fn answered(
  context: Context,
  person: Person,
  team: String,
  task_id: String,
  destination_id: String,
  post: Post,
) -> Response {
  let allowed = fn() {
    case
      thread_destination.allowed(
        context,
        person_id: person.id,
        team:,
        id: destination_id,
      )
    {
      Ok(Some(_)) -> Ok(Nil)
      Ok(None) -> Error(Denied)
      Error(_) -> Error(Unchecked)
    }
  }
  let #(outcome, response) = case send(post, allowed) {
    Ok(Nil) -> #(audit.Done, reply.ok([#("posted", json.bool(True))], 200))
    Error(Denied) -> #(audit.Denied, reply.problem("destination_denied", 409))
    Error(ChatFailed) -> #(audit.Unconfirmed, reply.problem("chat_failed", 502))
    Error(Unchecked) -> #(audit.Unconfirmed, reply.problem("try_again", 503))
  }
  record.keep(
    context,
    record.action(
      audit.Person(person.id),
      None,
      "card.thread_post",
      "teams/" <> team <> "/tasks/" <> task_id,
      outcome,
    ),
  )
  response
}

fn send(
  post: Post,
  allowed: fn() -> Result(Nil, Stopped),
) -> Result(Nil, Stopped) {
  let api = post.bot.api
  let call = fn(run: fn() -> Result(a, mattermost.ApiFailure)) {
    use Nil <- result.try(allowed())
    run()
    |> result.map_error(mattermost.api_failure_to_string)
    |> log.failed("a card for a thread")
    |> result.replace_error(ChatFailed)
  }
  use Nil <- result.try(
    list.try_each(post.parts, fn(part) {
      call(fn() { api.send(post.address, part, []) })
    }),
  )
  list.sized_chunk(post.files, mattermost.post_files)
  |> list.try_each(fn(chunk) {
    use uploaded <- result.try(
      list.try_map(chunk, fn(file) {
        call(fn() { api.upload(post.address, file.name, file.content) })
      }),
    )
    call(fn() { api.send(post.address, "", uploaded) })
  })
}
