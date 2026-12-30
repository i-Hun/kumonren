//// What a bucket holds, page after page.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set.{type Set}
import objects/ports.{type Bucket, type Failure, type Page}

type Step(state) {
  Continue(state)
  Done(state)
}

/// All our names in a bucket, without those of an earlier one.
pub fn names(bucket: Bucket) -> Result(List(String), Failure) {
  walk(bucket.list, "", set.new(), [], fn(found, names) {
    Continue(list.append(names, found))
  })
}

/// A negative answer requires reading all pages, not just those with names.
pub fn contains(
  page: fn(String) -> Result(Page, Failure),
  name: String,
) -> Result(Bool, Failure) {
  walk(page, "", set.new(), False, fn(_, names) {
    case list.contains(names, name) {
      True -> Done(True)
      False -> Continue(False)
    }
  })
}

fn walk(
  page: fn(String) -> Result(Page, Failure),
  cursor: String,
  seen: Set(String),
  found: state,
  step: fn(state, List(String)) -> Step(state),
) -> Result(state, Failure) {
  use listed <- result.try(page(cursor))
  case step(found, listed.names), listed.next {
    Done(answer), _ | Continue(answer), None -> Ok(answer)
    Continue(answer), Some(next) ->
      case next == "" || set.contains(seen, next) {
        True -> Error(ports.Defect("S3: a list that does not go on"))
        False -> walk(page, next, set.insert(seen, next), answer, step)
      }
  }
}
