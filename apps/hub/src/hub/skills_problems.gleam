//// The pages that say why a skill was not shown or a step not taken.

import gleam/int
import hub/pages
import hub/skills_pages
import lustre/element/html as h
import skill_hub
import wisp.{type Response}

fn problem(title: String, text: String, status: Int) -> Response {
  pages.page(title, [h.p([], [h.text(text)]), skills_pages.all()], status)
}

/// Also for a skill that the person may not use.
pub fn not_found() -> Response {
  problem("Not found", "There is no such skill.", 404)
}

pub fn denied() -> Response {
  problem("Nothing changed", "Your role does not allow this step.", 403)
}

pub fn stale() -> Response {
  problem(
    "Nothing changed",
    "The skill is not as you saw it, or one with this name exists already. Open it again.",
    409,
  )
}

pub fn review_busy(version: Int) -> Response {
  problem(
    "Nothing changed",
    "Version " <> int.to_string(version) <> " is in review. Decide on it first.",
    409,
  )
}

pub fn check_failed(found: List(skill_hub.Finding)) -> Response {
  pages.page(
    "Nothing changed",
    [skills_pages.findings(found), skills_pages.all()],
    422,
  )
}

pub fn never_checked() -> Response {
  problem(
    "Not usable",
    "This version was published without the check, so nobody can use it.",
    409,
  )
}

pub fn invalid(field: String) -> Response {
  problem("Nothing changed", "This value is not valid: " <> field <> ".", 422)
}

pub fn no_answer() -> Response {
  problem(
    "No answer",
    "The database gives no answer now. Open the skill to see what was stored.",
    503,
  )
}
