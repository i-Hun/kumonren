//// Public too: what a text is meant as, for a list that shows agents apart
//// from skills.

import gleam/list
import skill_hub.{type File}

/// Whether the files are meant as an agent, finished or not: `AGENT.md` without
/// `SKILL.md`. A draft need not pass the check yet.
pub fn is_agent(files: List(File)) -> Bool {
  let has = fn(path) { list.any(files, fn(file) { file.path == path }) }
  has("AGENT.md") && !has("SKILL.md")
}
