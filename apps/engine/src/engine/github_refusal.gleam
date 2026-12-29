//// What the text of a failed read of GitHub says about it.

import change_github.{type Problem} as github
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// The server of GitHub tools writes a refusal as `... URL: 404 Not Found []`.
pub fn cause(why: String) -> Problem {
  [401, 404, 422]
  |> list.find(fn(status) {
    string.contains(why, ": " <> int.to_string(status) <> " ")
  })
  |> result.map(github.Rejected)
  |> result.unwrap(github.Unanswered)
}
