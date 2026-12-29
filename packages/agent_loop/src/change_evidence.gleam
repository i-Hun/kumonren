//// Revision-scoped evidence, not a review decision. Only GitHub metadata
//// crosses this boundary. Keep IDs so a consumer can fetch the original data.

import change_github.{type Pin, type Problem, type Pull, Incomplete, Mismatch} as github
import change_revision.{
  type Check, type Feedback, type Revision, Check, Feedback,
}
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/result

type Run {
  Run(
    workflow: Int,
    id: Int,
    branch: String,
    sha: String,
    event: String,
    pulls: List(Int),
    status: String,
    conclusion: String,
    url: String,
  )
}

fn workflow() -> decode.Decoder(Run) {
  use workflow <- decode.field("workflow_id", decode.int)
  use id <- decode.field("id", decode.int)
  use branch <- decode.field("head_branch", decode.string)
  use sha <- decode.field("head_sha", decode.string)
  use event <- decode.field("event", decode.string)
  use pulls <- decode.field("pull_requests", decode.list(decode.int))
  use status <- decode.field("status", decode.string)
  use conclusion <- decode.optional_field("conclusion", "", decode.string)
  use url <- decode.field("html_url", decode.string)
  decode.success(Run(
    workflow,
    id,
    branch,
    sha,
    event,
    pulls,
    status,
    conclusion,
    url,
  ))
}

/// get_check_runs drops the SHA. actions_list preserves both it and the PRs.
/// A missing run is pending, never a successful check. No first-page wins.
pub fn checks(
  pin: Pin,
  pull: Pull,
  rev: Revision,
  text: String,
) -> Result(#(List(Check), List(Int)), Problem) {
  let decoder = {
    use total <- decode.field("total_count", decode.int)
    use runs <- decode.field("workflow_runs", decode.list(workflow()))
    decode.success(#(total, runs))
  }
  use #(total, runs) <- result.try(github.parse(text, decoder))
  use <- bool.guard(
    total != list.length(runs) || total > 100,
    Error(Incomplete),
  )
  use <- bool.guard(
    !list.all(runs, fn(run) {
      run.branch == pin.branch
      && run.event == "pull_request"
      && run.id > 0
      && run.pulls == [pull.number]
      && github.sha(run.sha)
      && run.url == github.url(pin) <> "/actions/runs/" <> int.to_string(run.id)
    }),
    Error(Mismatch),
  )
  let fence = change_revision.baseline(rev)
  // Even a run for a head not yet tracked predates any future move to it.
  let excluded =
    list.filter_map(runs, fn(run) {
      case fence || run.sha != pull.head {
        True -> Ok(run.id)
        False -> Error(Nil)
      }
    })
  let eligible =
    list.filter(runs, fn(run) {
      !fence && run.sha == pull.head && !list.contains(rev.retired, run.id)
    })
  use checks <- result.map(list.try_map(pin.workflows, check(eligible, _)))
  #(checks, excluded)
}

fn check(runs: List(Run), workflow: Int) -> Result(Check, Problem) {
  let current = list.filter(runs, fn(run) { run.workflow == workflow })
  case current {
    [] -> Ok(Check(workflow, 0, "pending"))
    [run] -> {
      use outcome <- result.map(case run.status, run.conclusion {
        "completed", "success" -> Ok("success")
        "completed", "" -> Error(Incomplete)
        "completed", _ -> Ok("failure")
        "queued", ""
        | "in_progress", ""
        | "pending", ""
        | "requested", ""
        | "waiting", ""
        -> Ok("pending")
        _, _ -> Error(Incomplete)
      })
      Check(workflow, run.id, outcome)
    }
    _ -> Error(github.Ambiguous)
  }
}

pub fn feedback(
  pin: Pin,
  pull: Pull,
  text: String,
) -> Result(List(Feedback), Problem) {
  let decoder = {
    use id <- decode.field("id", decode.int)
    use author <- decode.field("user", decode.at(["id"], decode.int))
    use state <- decode.field("state", decode.string)
    use url <- decode.field("html_url", decode.string)
    use sha <- decode.field("commit_id", decode.string)
    decode.success(#(Feedback(id, author, state), url, sha))
  }
  use reviews <- result.try(github.parse(text, decode.list(decoder)))
  // get_reviews has no total. A full page cannot establish completeness.
  use <- bool.guard(list.length(reviews) >= 100, Error(Incomplete))
  let prefix = github.link(pin, pull.number) <> "#pullrequestreview-"
  use before, row <- list.try_fold(reviews, [])
  let #(review, url, sha) = row
  use <- bool.guard(
    review.review <= 0
      || review.author <= 0
      || !github.sha(sha)
      || url != prefix <> int.to_string(review.review),
    Error(Mismatch),
  )
  use <- bool.guard(sha != pull.head, Ok(before))
  case review.state {
    "CHANGES_REQUESTED" | "COMMENTED" -> Ok([review, ..before])
    // Not the authenticated agent review. No provider text can grant that.
    "APPROVED" | "DISMISSED" -> Ok(before)
    _ -> Error(Incomplete)
  }
}
