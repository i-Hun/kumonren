import ffi
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import launcher/hosts

fn book() -> hosts.Book {
  let book = hosts.new()
  let assert Ok(_) = hosts.start(book)
  book
}

fn operate(
  book: hosts.Book,
  allowed: Option(List(String)),
  work: fn() -> Nil,
) -> Option(List(String)) {
  let given = process.new_subject()
  let assert Ok(Nil) =
    hosts.with(
      book,
      "a-1",
      allowed,
      busy: Nil,
      give: fn(in_force) {
        process.send(given, in_force)
        Ok(Nil)
      },
      work: fn() {
        work()
        Ok(Nil)
      },
    )
  let assert Ok(in_force) = process.receive(given, 1000)
  in_force
}

/// Two conversations of one person at the same time, one with a narrow agent.
pub fn operations_at_the_same_time_get_what_all_allow_test() -> Nil {
  let book = book()
  assert hosts.current(book, "a-1") == Error(hosts.NoOperation)
  let inner = process.new_subject()
  let outer =
    operate(book, Some(["pypi.org", "mirror.example.com"]), fn() {
      process.send(inner, operate(book, Some(["pypi.org"]), fn() { Nil }))
      process.send(inner, operate(book, None, fn() { Nil }))
    })
  assert outer == Some(["pypi.org", "mirror.example.com"])
  assert process.receive(inner, 1000) == Ok(Some(["pypi.org"]))
  assert process.receive(inner, 1000)
    == Ok(Some(["pypi.org", "mirror.example.com"]))
  // Alone again, the next operation gets its own list.
  assert operate(book, None, fn() { Nil }) == None
  assert hosts.current(book, "a-1") == Ok(None)
}

pub fn a_list_that_was_not_given_runs_nothing_test() -> Nil {
  let book = book()
  assert hosts.with(
      book,
      "a-1",
      Some([]),
      busy: "busy",
      give: fn(_) { Error("refused") },
      work: fn() { Ok("ran") },
    )
    == Error("refused")
  assert operate(book, None, fn() { Nil }) == None
}

/// A start takes long, and a command with a narrower list comes meanwhile.
pub fn a_start_cannot_write_its_list_over_a_narrower_one_test() -> Nil {
  let book = book()
  // What the sandbox was given, in the order in which it arrived.
  let written = process.new_subject()
  let entered = process.new_subject()
  let done = process.new_subject()
  process.spawn(fn() {
    let assert Ok(Nil) =
      hosts.start_with(book, "a-1", None, busy: Nil, start: fn(in_force) {
        process.send(entered, Nil)
        process.sleep(150)
        process.send(written, in_force)
        Ok(Nil)
      })
    process.send(done, Nil)
  })
  let assert Ok(Nil) = process.receive(entered, 1000)
  let assert Ok(Nil) =
    hosts.with(
      book,
      "a-1",
      Some(["pypi.org"]),
      busy: Nil,
      give: fn(in_force) {
        process.send(written, in_force)
        Ok(Nil)
      },
      work: fn() { Ok(Nil) },
    )
  let assert Ok(Nil) = process.receive(done, 1000)
  assert process.receive(written, 1000) == Ok(None)
  assert process.receive(written, 1000) == Ok(Some(["pypi.org"]))
}

/// Holds the turn of the sandbox, or the work after it, until it is killed.
fn stuck(book: hosts.Book, in_give: Bool) -> process.Pid {
  let held = process.new_subject()
  let hold = fn() {
    process.send(held, Nil)
    process.sleep_forever()
    Ok(Nil)
  }
  let pid =
    process.spawn_unlinked(fn() {
      hosts.with(
        book,
        "a-1",
        Some([]),
        busy: Nil,
        give: fn(_) {
          case in_give {
            True -> hold()
            False -> Ok(Nil)
          }
        },
        work: hold,
      )
    })
  let assert Ok(Nil) = process.receive(held, 1000)
  pid
}

pub fn an_operation_without_a_turn_does_not_run_test() -> Nil {
  let book = hosts.new_waiting(100)
  let assert Ok(_) = hosts.start(book)
  let holder = stuck(book, True)
  let ran = process.new_subject()
  assert hosts.with(
      book,
      "a-1",
      None,
      busy: "busy",
      give: fn(_) { Ok(process.send(ran, "give")) },
      work: fn() { Ok(process.send(ran, "work")) },
    )
    == Error("busy")
  assert process.receive(ran, 0) == Error(Nil)
  process.kill(holder)
}

pub fn a_killed_caller_leaves_neither_the_queue_nor_its_list_test() -> Nil {
  use in_give <- list.each([True, False])
  let book = hosts.new_waiting(500)
  let assert Ok(_) = hosts.start(book)
  process.kill(stuck(book, in_give))
  // The book learns of it a moment later.
  process.sleep(50)
  assert operate(book, None, fn() { Nil }) == None
}

/// A refused operation must not narrow what another one that runs may reach.
pub fn an_operation_that_does_not_fit_changes_no_hosts_test() -> Nil {
  let book = book()
  let wide = Some(["pypi.org"])
  let _ =
    operate(book, wide, fn() {
      let never = fn(_) { panic as "a refused operation gave its list" }
      assert hosts.with_fitting(
          book,
          "a-1",
          Some([]),
          busy: "busy",
          fits: fn() { Error("other image") },
          give: never,
          work: fn() { Ok("ran") },
        )
        == Error("other image")
      assert hosts.current(book, "a-1") == Ok(wide)
      assert hosts.start_fitting(
          book,
          "a-1",
          Some([]),
          busy: "busy",
          fits: fn() { Error("other image") },
          replaced: fn() { False },
          start: never,
        )
        == Error("other image")
      assert hosts.current(book, "a-1") == Ok(wide)
    })
  Nil
}

/// Another operation may make the sandbox while this one waits for its turn.
pub fn fit_is_asked_again_in_the_turn_test() -> Nil {
  let book = book()
  let looks = process.new_subject()
  process.send(looks, Ok(Nil))
  process.send(looks, Error("other image"))
  assert hosts.with_fitting(
      book,
      "a-1",
      None,
      busy: "busy",
      fits: fn() {
        let assert Ok(look) = process.receive(looks, 0)
        look
      },
      give: fn(_) { panic as "a sandbox that does not fit got a list" },
      work: fn() { Ok("ran") },
    )
    == Error("other image")
}

/// The start replaces a sandbox that is broken or absent.
pub fn a_sandbox_that_is_replaced_starts_although_it_does_not_fit_test() -> Nil {
  let book = book()
  assert hosts.start_fitting(
      book,
      "a-1",
      Some([]),
      busy: "busy",
      fits: fn() { Error("other image") },
      replaced: fn() { True },
      start: fn(_) { Ok(Nil) },
    )
    == Ok(Nil)
  assert hosts.current(book, "a-1") == Ok(Some([]))
}

/// The old launcher waits for its command, the new one is already the proxy.
pub fn a_command_of_the_launcher_before_keeps_its_hosts_test() -> Nil {
  let old = book()
  let handed = process.new_subject()
  // Far enough ahead for a slow runner to get there before it.
  let until = ffi.wall_ms() + 3000
  assert hosts.running(old, until) == []
  let _ =
    operate(old, Some(["pypi.org"]), fn() {
      process.send(handed, hosts.running(old, until))
    })
  assert hosts.running(old, until) == []
  let assert Ok(handed) = process.receive(handed, 1000)
  let pypi = Some(["pypi.org"])
  assert handed == [hosts.Handed("a-1", pypi, [#(pypi, until)])]

  let next = after(handed)
  assert hosts.current(next, "a-1") == Ok(pypi)
  // It may still run, so a new command does not widen its list.
  assert operate(next, None, fn() { Nil }) == pypi
  // The next stop hands it over too, and it does not last longer for that.
  assert hosts.running(next, until + 60_000) == handed
  process.sleep(int.max(0, until - ffi.wall_ms()) + 100)
  assert hosts.running(next, until) == []
  assert operate(next, None, fn() { Nil }) == None
}

fn after(handed: List(hosts.Handed)) -> hosts.Book {
  let next = hosts.new()
  let assert Ok(_) = hosts.start_after(next, handed)
  next
}

/// The sandbox keeps the narrow list after its operation, and so does the next
/// launcher. As in the old one, the next operation asks only those that run.
pub fn the_next_launcher_is_as_narrow_as_the_old_one_was_test() -> Nil {
  let old = book()
  let handed = process.new_subject()
  let until = ffi.wall_ms() + 60_000
  let _ =
    operate(old, None, fn() {
      assert operate(old, Some([]), fn() { Nil }) == Some([])
      assert hosts.current(old, "a-1") == Ok(Some([]))
      process.send(handed, hosts.running(old, until))
    })
  let assert Ok(handed) = process.receive(handed, 1000)
  let next = after(handed)
  assert hosts.current(next, "a-1") == Ok(Some([]))
  assert operate(next, Some(["pypi.org"]), fn() { Nil }) == Some(["pypi.org"])
}

/// Nobody took the place of the old launcher for a long time.
pub fn a_book_of_long_ago_is_forgotten_test() -> Nil {
  let past = ffi.wall_ms() - 1
  let next = after([hosts.Handed("a-1", None, [#(None, past)])])
  assert hosts.current(next, "a-1") == Error(hosts.NoOperation)
  assert hosts.running(next, past) == []
}
