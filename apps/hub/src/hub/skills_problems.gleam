//// The pages that say why a skill was not shown or a step not taken. A page
//// for a refused save shows the text that was sent, so it is not lost.

import gleam/int
import gleam/list
import hub/pages
import hub/skills_pages
import lustre/element.{type Element}
import lustre/element/html as h
import skill_hub
import wisp.{type Response}

pub type Problem {
  Problem(title: String, body: List(Element(Nil)), status: Int)
}

/// `sent` are the files of the form that was refused.
pub fn page(problem: Problem, sent: List(skill_hub.File)) -> Response {
  let kept = case sent {
    [] -> []
    _ -> [
      h.h2([], [h.text("What you sent")]),
      ..list.map(sent, skills_pages.file)
    ]
  }
  pages.page(
    problem.title,
    list.flatten([problem.body, kept, [skills_pages.all()]]),
    problem.status,
  )
}

fn says(title: String, text: String, status: Int) -> Problem {
  Problem(title, [h.p([], [h.text(text)])], status)
}

/// Also for a skill that the person may not use.
pub fn not_found() -> Problem {
  says("Not found", "There is no such skill.", 404)
}

pub fn denied() -> Problem {
  says("Nothing changed", "Your role does not allow this step.", 403)
}

pub fn stale() -> Problem {
  says(
    "Nothing changed",
    "The skill is not as you saw it, or one with this name exists already. Open it again.",
    409,
  )
}

pub fn review_busy(version: Int) -> Problem {
  says(
    "Nothing changed",
    "Version " <> int.to_string(version) <> " is in review. Decide on it first.",
    409,
  )
}

pub fn published_not_used() -> Problem {
  says(
    "Published",
    "The version is published, but putting it to use did not work. Open the skill to see which version is in use.",
    409,
  )
}

pub fn check_failed(found: List(skill_hub.Finding)) -> Problem {
  Problem("Nothing changed", [skills_pages.findings(found)], 422)
}

pub fn never_checked() -> Problem {
  says(
    "Not usable",
    "This version was published without the check, so nobody can use it.",
    409,
  )
}

pub fn invalid(field: String) -> Problem {
  let text = case field {
    "name" ->
      "A name is up to 64 of a-z, 0-9 and hyphen, with no hyphen at an end or next to another."
    "body" | "files" -> "The files together are larger than 1 MB."
    _ -> "This value is not valid: " <> field <> "."
  }
  says("Nothing changed", text, 422)
}

pub fn no_answer() -> Problem {
  says(
    "No answer",
    "The database gives no answer now. Open the skill to see what was stored.",
    503,
  )
}
