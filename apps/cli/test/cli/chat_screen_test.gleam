import cli/chat_screen
import gleam/erlang/process
import gleam/option.{None}

pub fn fullscreen_keeps_only_the_latest_busy_navigation_for_after_the_turn_test() -> Nil {
  let lines = process.new_subject()
  let screen = chat_screen.new(chat_screen.Fullscreen(lines, fn(_) { Nil }))
  chat_screen.keep(screen, "/list")
  chat_screen.keep(screen, "/cards")
  chat_screen.keep(screen, "yes")
  assert chat_screen.answer(screen, "Allow?", fn() { False }) == None
  process.send(lines, chat_screen.Typed("fresh message"))
  assert chat_screen.next(screen) == chat_screen.Typed("/cards")
  assert chat_screen.next(screen) == chat_screen.Typed("fresh message")
}

pub fn quitting_takes_priority_over_busy_navigation_test() -> Nil {
  let lines = process.new_subject()
  let screen = chat_screen.new(chat_screen.Fullscreen(lines, fn(_) { Nil }))
  chat_screen.keep(screen, "/cards")
  chat_screen.keep(screen, "/quit")
  assert chat_screen.next(screen) == chat_screen.Typed("/quit")
}
