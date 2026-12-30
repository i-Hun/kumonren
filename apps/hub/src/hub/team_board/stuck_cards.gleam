//// Sends the notices of personal cards to their conversations. Cards that the
//// agent may decide go in one message per conversation;
//// every other notice is left to the caller.

import gleam/bool
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/message_intake
import hub/person_calls
import hub/run_delivery
import hub/team_board/shared
import hub/team_board/stuck_message
import hub/team_board/stuck_state.{type Stuck}
import hub/trigger_loop
import sessions
import task_personal.{type Notice}
import task_stuck
import tasks
import wisp

/// The cards of one message. The others go with the next pass.
const cards_at_once = 10

/// Why a card or the choices of its person were not read.
type Unread {
  Unread(detail: String)
}

type Way {
  /// As any notice, with what the agent has tried already.
  Tell(notice: Notice, tried: List(String))
  Hand(notice: Notice, task: tasks.Task, stuck: Stuck, person: String)
  /// It could not be read: the next pass looks again.
  Later
  /// Nobody is told: the notice is only removed.
  Consume(notice: Notice)
}

pub fn notify(context: Context) -> Nil {
  case task_personal.pending(context.database) {
    Error(reason) ->
      wisp.log_warning("card notices not read: " <> string.inspect(reason))
    Ok(rows) -> send(context, rows)
  }
}

fn send(context: Context, notices: List(Notice)) -> Nil {
  let ways = list.map(notices, way(context, _))
  list.each(ways, fn(way) {
    case way {
      Tell(notice, tried) -> tell(context, notice, tried)
      Consume(notice) -> consume(context, notice)
      Hand(..) | Later -> Nil
    }
  })
  let handed =
    list.filter_map(ways, fn(way) {
      case way {
        Hand(notice, task, stuck, person) -> Ok(#(notice, task, stuck, person))
        Tell(..) | Consume(..) | Later -> Error(Nil)
      }
    })
  list.map(handed, fn(card) { { card.0 }.session_id })
  |> list.unique
  |> list.each(fn(session) {
    hand(
      context,
      session,
      list.filter(handed, fn(card) { { card.0 }.session_id == session }),
    )
  })
}

/// The message about one card that informs and asks for nothing. `tried`: what
/// the agent decided before the card got stuck in the same way again.
fn tell(context: Context, notice: Notice, tried: List(String)) -> Nil {
  use <- bool.guard(context.reports != [], Nil)
  case access.right_of(context, notice.session_id), access.sandbox(context) {
    Ok(right), Some(sandbox) if right.team == None -> {
      use <- bool.guard(notice.board_id != "person/" <> right.person, Nil)
      use <- bool.guard(
        trigger_loop.may_start(context, right.person) != Ok(Nil),
        Nil,
      )
      let again = case tried {
        [] -> []
        _ -> [#("stuck_again_after", json.array(tried, json.string))]
      }
      let data =
        json.object([
          #("card", json.string(notice.task_id)),
          #("title", json.string(notice.title)),
          #("revision", json.int(notice.claim_no)),
          #("event", json.string(notice.event)),
          #("detail", json.string(notice.detail)),
          ..again
        ])
        |> json.to_string
      let message =
        trigger_loop.with_data(
          "Personal board update. Inform the owner. This is not authorization to act.",
          data,
        )
      let key = "card-update-" <> int.to_string(notice.id)
      accept(
        context,
        right.person,
        notice.session_id,
        key,
        message,
        sandbox.name_of(right.person),
        message_intake.Notice(notice.id, notice.turn_id),
      )
    }
    _, _ -> Nil
  }
}

fn consume(context: Context, notice: Notice) -> Nil {
  case
    task_personal.deliver(
      context.database,
      notice.id,
      notice.session_id,
      notice.turn_id,
    )
  {
    Ok(_) -> Nil
    Error(failure) ->
      wisp.log_warning("card notice not removed: " <> string.inspect(failure))
  }
}

fn way(context: Context, notice: Notice) -> Way {
  use <- bool.lazy_guard(
    !list.contains(["blocked", "question", "review", "idea"], notice.event),
    fn() { Tell(notice, []) },
  )
  // One event starts one turn, also when it was queued a second time.
  case task_stuck.notice_handed(context.database, notice.id) {
    Ok(True) -> Consume(notice)
    Ok(False) -> waiting_way(context, notice)
    Error(refusal) -> {
      wisp.log_warning("stuck card not read: " <> string.inspect(refusal))
      Later
    }
  }
}

fn waiting_way(context: Context, notice: Notice) -> Way {
  let plain = Tell(notice, [])
  case access.right_of(context, notice.session_id) {
    Ok(right) if right.team == None -> {
      use <- bool.guard(notice.board_id != "person/" <> right.person, plain)
      case decide(context, notice, right.person) {
        Ok(way) -> way
        Error(reason) -> {
          wisp.log_warning("stuck card not read: " <> reason.detail)
          Later
        }
      }
    }
    Ok(_) -> plain
    // Told now, a stuck card would lose its turn: look again.
    Error(_) -> Later
  }
}

fn decide(
  context: Context,
  notice: Notice,
  person: String,
) -> Result(Way, Unread) {
  let db = context.database
  let plain = Tell(notice, [])
  use task <- result.try(
    read(tasks.get(tasks.postgres(db), notice.board_id, notice.task_id)),
  )
  use found <- result.try(read(stuck_state.of(db, notice.board_id, task)))
  case found {
    Some(stuck) if stuck.claim_no == notice.claim_no && !stuck.kept_by_person -> {
      use lets <- result.try(
        read(person_calls.lets(
          context,
          db,
          person,
          notice.session_id,
          stuck.aspect,
        )),
      )
      use <- bool.guard(!lets, Ok(plain))
      use handed <- result.try(
        read(task_stuck.handed(
          db,
          task.task_id,
          stuck.claim_no,
          stuck.comment_id,
          stuck.digest,
        )),
      )
      use tried <- result.map(read(task_stuck.tried(db, task.task_id)))
      case handed.same_reason, tried {
        True, [_, ..] -> Tell(notice, list.map(tried, fn(one) { one.code }))
        _, _ -> Hand(notice, task, stuck, person)
      }
    }
    // Somebody has started or dropped the idea already.
    Some(_) | None if notice.event == "idea" -> Ok(Consume(notice))
    Some(_) | None -> Ok(plain)
  }
}

fn read(found: Result(a, b)) -> Result(a, Unread) {
  result.map_error(found, fn(failure) { Unread(string.inspect(failure)) })
}

fn hand(
  context: Context,
  session_id: String,
  found: List(#(Notice, tasks.Task, Stuck, String)),
) -> Nil {
  use <- bool.guard(context.reports != [], Nil)
  let cards =
    list.map(found, fn(card) { { card.1 }.task_id })
    |> list.unique
    |> list.take(cards_at_once)
  let found =
    list.filter(found, fn(card) { list.contains(cards, { card.1 }.task_id) })
  case found, access.sandbox(context) {
    [#(_, _, _, person), ..], Some(sandbox) -> {
      use <- bool.guard(trigger_loop.may_start(context, person) != Ok(Nil), Nil)
      let asked = list.map(found, fn(card) { #(card.1, card.2) })
      case stuck_message.of(context, session_id, person, asked) {
        Error(person_calls.Unread) ->
          wisp.log_warning("stuck cards not sent: settings not read")
        Ok(#(text, sent)) -> {
          // A card that did not fit keeps its notice for the next pass.
          let found =
            list.filter(found, fn(card) {
              list.contains(sent, { card.1 }.task_id)
            })
          let sandbox = sandbox.name_of(person)
          hand_over(context, person, session_id, sandbox, found, text)
        }
      }
    }
    _, _ -> Nil
  }
}

fn hand_over(
  context: Context,
  person: String,
  session_id: String,
  sandbox: String,
  found: List(#(Notice, tasks.Task, Stuck, String)),
  text: String,
) -> Nil {
  let notices =
    list.map(found, fn(card) { #({ card.0 }.id, { card.0 }.turn_id) })
  let handed =
    list.map(found, fn(card) {
      let #(_, task, stuck, _) = card
      message_intake.Handed(
        task.task_id,
        stuck.claim_no,
        stuck.comment_id,
        stuck.digest,
      )
    })
  // A request key is short: half of the digest is plenty.
  let ids = list.map(notices, fn(notice) { int.to_string(notice.0) })
  let key = "card-stuck-" <> string.slice(shared.digest(ids), 0, 32)
  let work = message_intake.Cards(notices, handed)
  accept(context, person, session_id, key, text, sandbox, work)
}

/// The notices go with the message, and so does the wish for its answer in the
/// chat, when the cards came from there.
fn accept(
  context: Context,
  person: String,
  session_id: String,
  key: String,
  text: String,
  sandbox: String,
  work: message_intake.Selection,
) -> Nil {
  let accepted = {
    use place <- result.try(
      run_delivery.place(context, person, session_id)
      |> result.replace_error(sessions.TryAgain),
    )
    let told = fn(transaction, receipt: sessions.Receipt) {
      run_delivery.told(transaction, place, key, receipt.sequence)
      |> result.replace_error(sessions.TryAgain)
    }
    let choice = message_intake.Report(work, told)
    context.accept_with_choice(session_id, key, text, sandbox, choice)
  }
  case accepted {
    Ok(_) -> Nil
    Error(reason)
      if reason == sessions.TryAgain || reason == sessions.TurnStopped
    -> Nil
    Error(reason) ->
      wisp.log_warning("card message not sent: " <> string.inspect(reason))
  }
}
