//// The turns of a chat on the screen: the reply as it comes, the tools that
//// it calls, and the yes or the answer that it waits for.

import cli/api
import cli/chat_ask.{type At, At}
import cli/chat_screen.{type Screen, Closed, Typed}
import cli/command.{type Place}
import cli/conversation.{type Turn}
import cli/events
import cli/follow.{type Watch}
import cli/hub.{type Hub}
import cli/view
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

/// Whether the person goes on with the chat.
pub type After {
  Stays
  Leaves
}

type Watched {
  Watched(
    at: At,
    /// The turn whose steps are on the screen.
    steps: Subject(Seen),
  )
}

/// How many steps of a turn were read, and the cursor after them.
type Seen {
  Seen(turn: String, count: Int, after: String)
}

/// How a watched turn ended.
type End {
  Ended(turn: String)
  /// The person cannot be asked any more, or the hub cannot be read.
  GivenUp
  Quit
}

/// Shows what runs in the conversation until the message `sent` has its answer,
/// or nothing runs. A turn that runs already comes first: a later message gets
/// its turn only after it.
pub fn follow(
  hub: Hub,
  place: Place,
  screen: Screen,
  sent: Option(Int),
) -> After {
  let watched = Watched(At(hub, place, screen), process.new_subject())
  settle(watched, sent, [])
}

fn settle(watched: Watched, sent: Option(Int), shown: List(String)) -> After {
  let At(hub:, place:, screen:) = watched.at
  case chat_ask.read(hub, place) {
    Error(failure) -> {
      chat_screen.say(screen, hub.describe(failure))
      Stays
    }
    Ok(messages) ->
      case conversation.first_active(messages), sent {
        Some(sequence), _ -> watch(watched, sequence, sent, shown)
        None, None -> Stays
        None, Some(own) ->
          case conversation.turn_of(messages, own) {
            conversation.Cancelled -> {
              chat_screen.say(screen, "The message was cancelled.")
              Stays
            }
            conversation.Pending -> {
              process.sleep(500)
              case waiting_input(watched, None) {
                True -> Leaves
                False -> settle(watched, sent, shown)
              }
            }
            conversation.AnsweredBy(turn) ->
              case list.contains(shown, turn.id) {
                True -> Stays
                False -> watch(watched, own, sent, shown)
              }
          }
      }
  }
}

fn watch(
  watched: Watched,
  sequence: Int,
  sent: Option(Int),
  shown: List(String),
) -> After {
  let screen =
    follow.Screen(
      say: fn(text) { chat_screen.part(watched.at.screen, view.clean(text)) },
      event: fn(data) {
        case events.turn_id(data) {
          Some(turn) -> heed(watched, turn)
          None -> Nil
        }
      },
      meanwhile: fn(turn) {
        show_steps(watched, turn)
        heed(watched, turn.id)
      },
    )
  let target = follow.AnswerTo(sequence)
  let watch = follow.watch(watched.at.hub, watched.at.place, target, screen)
  let watch = case chat_screen.fullscreen(watched.at.screen) {
    True -> follow.bounded(watch)
    False -> watch
  }
  case go_on(watched, watch, []) {
    Ended(turn) -> settle(watched, sent, [turn, ..shown])
    GivenUp -> Stays
    Quit -> Leaves
  }
}

/// Stops the turn at /stop. Another line waits until the turn has ended.
fn heed(watched: Watched, turn: String) -> Nil {
  case chat_screen.typed(watched.at.screen) {
    None | Some(Closed) -> Nil
    Some(Typed("/stop")) -> {
      let _ =
        chat_ask.stop(watched.at.hub, watched.at.place, watched.at.screen, turn)
      Nil
    }
    Some(Typed(line)) -> {
      chat_screen.keep(watched.at.screen, line)
      heed(watched, turn)
    }
  }
}

/// Reads input while nothing is asked of the person. `True`: they leave.
fn waiting_input(watched: Watched, turn: Option(String)) -> Bool {
  case chat_screen.typed(watched.at.screen), turn {
    None, _ | Some(Closed), _ -> False
    Some(Typed("/quit")), _ | Some(Typed("/exit")), _ -> True
    Some(Typed("/stop")), Some(id) -> {
      let _ =
        chat_ask.stop(watched.at.hub, watched.at.place, watched.at.screen, id)
      waiting_input(watched, turn)
    }
    Some(Typed(line)), _ -> {
      chat_screen.keep(watched.at.screen, line)
      waiting_input(watched, turn)
    }
  }
}

/// The tools that the turn called since the last look. A failed reading shows
/// them at the next one.
fn show_steps(watched: Watched, turn: Turn) -> Nil {
  let seen = case chat_screen.cell(watched.steps, Seen(turn.id, 0, "")) {
    seen if seen.turn == turn.id -> seen
    _ -> Seen(turn.id, 0, "")
  }
  chat_screen.cell_set(watched.steps, seen)
  use <- bool.guard(turn.steps <= seen.count, Nil)
  let read = {
    let hub = watched.at.hub
    use body <- result.try(
      hub.call(hub, api.Steps(turn.id, seen.after), "", []),
    )
    hub.read(body, conversation.steps_decoder(), "steps")
  }
  case read {
    Error(_) -> Nil
    Ok(conversation.Steps(calls:, next:, more:)) -> {
      let fresh = list.filter(calls, fn(call) { call.0 > seen.count })
      list.each(fresh, fn(call) {
        case call.1 {
          Some(tool) ->
            chat_screen.say(watched.at.screen, "· " <> view.clean(tool))
          None -> Nil
        }
      })
      let count = list.fold(fresh, seen.count, fn(_, call) { call.0 })
      chat_screen.cell_set(watched.steps, Seen(turn.id, count, next))
      case more {
        True -> show_steps(watched, turn)
        False -> Nil
      }
    }
  }
}

/// `decided` are the cards and questions that the person is done with.
fn go_on(watched: Watched, watch: Watch, decided: List(String)) -> End {
  let screen = watched.at.screen
  case follow.until_rest(watch) {
    Error(failure) -> {
      chat_screen.say(screen, hub.describe(failure))
      GivenUp
    }
    Ok(follow.NoMessage) -> GivenUp
    Ok(follow.Cancelled(_)) -> {
      chat_screen.say(screen, "The message was cancelled.")
      GivenUp
    }
    Ok(follow.Reached(turn:, watch:, ..)) -> {
      show_steps(watched, turn)
      at_rest(watched, turn, watch, decided)
    }
  }
}

fn at_rest(
  watched: Watched,
  turn: Turn,
  watch: Watch,
  decided: List(String),
) -> End {
  let screen = watched.at.screen
  // The hub has not taken in the answer yet, or another person must give it.
  let later = fn() {
    process.sleep(500)
    case waiting_input(watched, Some(turn.id)) {
      True -> Quit
      False -> go_on(watched, watch, decided)
    }
  }
  let once = fn(id, ask: fn() -> chat_ask.Asked) {
    case list.contains(decided, id) {
      True -> later()
      False ->
        case ask() {
          chat_ask.Answered -> go_on(watched, watch, [id, ..decided])
          chat_ask.Again -> go_on(watched, watch, decided)
          chat_ask.NoInput -> GivenUp
          chat_ask.Quits -> Quit
        }
    }
  }
  let ended = fn() { Ended(turn.id) }
  case turn.state {
    conversation.Done(answer) -> {
      case view.clean(follow.unsaid(watch, answer)) {
        "" -> chat_screen.line_ended(screen)
        more -> chat_screen.part(screen, more <> "\n")
      }
      ended()
    }
    conversation.Failed(code) -> {
      chat_screen.say(screen, "The turn failed: " <> view.clean(code))
      ended()
    }
    conversation.Stopped -> {
      chat_screen.say(screen, "Stopped.")
      ended()
    }
    conversation.Waiting(Some(card), _) ->
      case card.waits_for {
        [] -> once(card.id, fn() { chat_ask.decide(watched.at, turn.id, card) })
        names -> {
          case list.contains(decided, card.id) {
            True -> Nil
            False -> chat_screen.say(screen, view.card_of_others(card, names))
          }
          case waiting_input(watched, Some(turn.id)) {
            True -> Quit
            False ->
              // Without input nobody is left to stop or leave the wait.
              case chat_screen.is_over(screen) {
                True -> {
                  chat_screen.say(
                    screen,
                    "No more input: the turn still waits.",
                  )
                  GivenUp
                }
                False -> {
                  process.sleep(500)
                  go_on(watched, watch, [card.id, ..decided])
                }
              }
          }
        }
      }
    conversation.Waiting(None, Some(question)) ->
      once(question.id, fn() { chat_ask.reply(watched.at, turn.id, question) })
    conversation.Running
    | conversation.Stopping
    | conversation.Waiting(None, None) -> go_on(watched, watch, decided)
  }
}
