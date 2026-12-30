import cli/command.{Compose, Helm}
import cli/setup/team_input
import cli/setup/team_output
import cli/setup/world.{Terminal, Untyped}
import gleam/dict
import gleam/list
import gleam/option

fn inputs(prefix: String) -> team_input.Inputs {
  let values =
    dict.from_list([
      #("KUMONREN_VERSION", "test"),
      #("DATABASE_URL", "postgresql://example.test/db"),
      #("KUMONREN_S3_URL", "https://s3.example.test"),
      #("KUMONREN_S3_REGION", "test"),
      #("KUMONREN_S3_BUCKET", "shared"),
      #("KUMONREN_S3_ACCESS_KEY", "id"),
      #("KUMONREN_S3_SECRET_KEY", "test-key"),
      #("KUMONREN_S3_PREFIX", prefix),
    ])
  team_input.Inputs(
    get: fn(name) { dict.get(values, name) |> option.from_result },
    terminal: Terminal(
      say: fn(_) { Nil },
      ask: fn(_) { Error(Untyped) },
      secret: fn(_) { Error(Untyped) },
    ),
    interactive: False,
  )
}

pub fn helm_setup_passes_the_selected_s3_directory_to_the_hub_test() -> Nil {
  let assert Ok(team_output.HelmInputs(infrastructure:, ..)) =
    team_output.deployment(inputs("team/prod"), Helm)
  assert list.contains(infrastructure, #("KUMONREN_S3_PREFIX", "team/prod"))
}

pub fn compose_setup_passes_the_external_bucket_and_directory_to_the_hub_test() -> Nil {
  let assert Ok(team_output.ComposeInputs(storage:, ..)) =
    team_output.deployment(inputs("team/prod"), Compose)
  assert list.contains(storage, #("KUMONREN_S3_URL", "https://s3.example.test"))
  assert list.contains(storage, #("KUMONREN_S3_BUCKET", "shared"))
  assert list.contains(storage, #("KUMONREN_S3_PREFIX", "team/prod"))
}

pub fn setup_refuses_an_invalid_directory_before_writing_files_test() -> Nil {
  use target <- list.each([Helm, Compose])
  assert team_output.deployment(inputs("team/../prod"), target)
    == Error(team_input.Invalid("KUMONREN_S3_PREFIX"))
}
