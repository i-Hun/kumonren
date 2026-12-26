//// The calls of the operations on agents that people wrote: success and each
//// error.

import gleam/http.{Get}
import gleam/http/request
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/skill_support.{type Skills}
import wisp.{type Request}

pub fn agent_operation(of: Operation) -> Nil {
  use skills <- skill_support.with_skills
  case of.method, of.path {
    Get, "/api/v1/written-agents" -> offered(of, skills)
    Get, "/api/v1/agent-parts" | Get, "/api/v1/agent-templates" ->
      of_a_scope(of, skills)
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn offered(of: Operation, skills: Skills) -> Nil {
  let asked = openapi_calls.get(of.path)
  let assert "team/" <> foreign = skills.foreign
  let hidden =
    openapi_calls.expect(
      skills.context,
      of,
      404,
      request.set_query(asked, [#("team", foreign)]),
    )
  openapi_calls.covered(of, [hidden, ..common(of, skills, asked)])
}

/// What only whoever writes in the scope of the query reads.
fn of_a_scope(of: Operation, skills: Skills) -> Nil {
  let asked = fn(scope) {
    openapi_calls.get(of.path) |> request.set_query([#("scope", scope)])
  }
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  openapi_calls.covered(of, [
    ask(403, asked("company")),
    ask(404, asked(skills.foreign)),
    ask(422, openapi_calls.get(of.path)),
    ..common(of, skills, asked(skill_support.mine))
  ])
}

/// Success, no token and the two ways in which the database fails.
fn common(
  of: Operation,
  skills: Skills,
  asked: Request,
) -> List(#(Int, String)) {
  let away = {
    use context <- broken.database_away(skills.context)
    openapi_calls.expect(context, of, 503, asked)
  }
  let defect = {
    use context <- broken.database_defect(skills.context)
    openapi_calls.expect(context, of, 500, asked)
  }
  [
    openapi_calls.expect(skills.context, of, 200, asked),
    openapi_calls.expect(
      skills.context,
      of,
      401,
      openapi_calls.without_token(asked),
    ),
    away,
    defect,
  ]
}
