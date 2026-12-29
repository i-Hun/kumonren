import change_github.{Ambiguous, Pin}
import change_observation.{Locate, More, Reader, Reviews, Runs, Target} as observation
import change_revision.{Check}
import engine/change_provider as provider
import gleam/string

const a = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

const b = "cccccccccccccccccccccccccccccccccccccccc"

fn reader(
  head: String,
  listing: String,
) -> observation.Reader(change_github.Problem) {
  Reader(
    fn(key, _) {
      case key {
        "repo" -> Ok(provider.repo)
        "runs" -> Ok(listing)
        _ -> Ok(provider.github(head).detail)
      }
    },
    fn(problem) { problem },
  )
}

fn takeover(ambiguous: Bool) -> Nil {
  let pin =
    Pin("shop", "prices", 42, "main", provider.base, provider.branch(), a, 7, [
      99,
    ])
  let first = Target("task-9", "pin", pin, "first")
  let second = Target(..first, turn: "second")
  let listing = case ambiguous {
    False -> provider.checks(b, [88])
    True -> {
      let assert [x, y, z, end] =
        string.split(provider.checks(a, [86, 87, 88]), a)
      x <> a <> y <> a <> z <> b <> end
    }
  }
  let old = reader(a, listing)
  let assert Ok(More(saved, Runs)) = observation.next(first, "", Locate, old)
  // The call completed, but the Runs stage was never committed.
  let result = observation.next(first, saved, Runs, old)
  case ambiguous {
    True -> {
      assert result == Error(Ambiguous)
    }
    False -> {
      let assert Ok(More(_, Reviews(_))) = result
      Nil
    }
  }
  let assert Ok(More(restarted, Locate)) = observation.start(second, saved)
  let current = reader(b, listing)
  let assert Ok(More(moved, Runs)) =
    observation.next(second, restarted, Locate, current)
  let assert Ok(More(_, Reviews(checks))) =
    observation.next(second, moved, Runs, current)
  assert checks == [Check(99, 0, "pending")]
}

pub fn abandoned_actions_reply_test() -> Nil {
  takeover(False)
}

pub fn ambiguous_actions_reply_test() -> Nil {
  takeover(True)
}
