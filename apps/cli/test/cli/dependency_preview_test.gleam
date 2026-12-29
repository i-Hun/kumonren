import cli/dependency_preview as preview
import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/string
import simplifile as fs

fn examples() -> #(BitArray, BitArray) {
  let assert Ok(profile) =
    fs.read_bits("../../test/dependency_update/profile.json")
  let assert Ok(recipe) =
    fs.read_bits("../../test/dependency_update/recipe.json")
  #(profile, recipe)
}

fn digest(bytes: BitArray) -> String {
  crypto.hash(crypto.Sha256, bytes)
  |> bit_array.base16_encode
  |> string.lowercase
}

pub fn preview_describes_work_and_evidence_not_results_test() -> Nil {
  let #(profile, recipe) = examples()
  let assert Ok(plan) =
    preview.preview(
      preview.example_access,
      preview.example_pins,
      profile,
      recipe,
    )
  list.each(
    [
      "Preview only",
      "github.com/example/hello-gleam",
      "owner: example",
      "58bb3ac48f2aa23a77d52c968d1203abc78cb54b",
      "gleam-project/v1",
      digest(profile),
      "dependency-update/v1",
      digest(recipe),
      "gleam_stdlib 1.3.1 -> 1.3.2",
      "gleam.toml, manifest.toml",
      "gleam@1.19.2, erlang@29.2",
      "300 seconds, 2 files",
      "update: [\"gleam\",\"deps\",\"update\",\"gleam_stdlib\"]",
      "format: [\"gleam\",\"format\",\"--check\",\"src\",\"test\"]",
      "build: [\"gleam\",\"build\",\"--warnings-as-errors\"]",
      "test: [\"gleam\",\"test\"]",
      "Reviewer: independent-agent",
      "Output: pull-request",
      "Evidence: dependency-diff, check-results, review-report",
    ],
    fn(required) {
      assert string.contains(plan, required)
    },
  )
}

pub fn only_the_caller_can_grant_the_exact_scope_test() -> Nil {
  let #(profile, recipe) = examples()
  let assert preview.Allow(repo, owner, base) = preview.example_access
  list.each(
    [
      preview.Deny,
      preview.Allow(repo <> "-fork", owner, base),
      preview.Allow(repo, "other", base),
      preview.Allow(repo, owner, "0000000000000000000000000000000000000001"),
    ],
    fn(access) {
      assert preview.preview(access, preview.example_pins, profile, recipe)
        == Error(preview.AccessDenied)
    },
  )
}

pub fn both_pins_cover_the_original_bytes_before_decoding_test() -> Nil {
  let #(profile, recipe) = examples()
  let access = preview.example_access
  let pins = preview.example_pins
  assert preview.preview(access, pins, <<profile:bits, 32>>, recipe)
    == Error(preview.ProfilePinMismatch)
  assert preview.preview(access, pins, profile, <<recipe:bits, 10>>)
    == Error(preview.RecipePinMismatch)
  assert preview.preview(access, pins, profile, <<255>>)
    == Error(preview.RecipePinMismatch)
}

// Deliberately trust the altered bytes to exercise validation past both pins.
fn changed(bytes: BitArray, old: String, new: String) -> BitArray {
  let assert Ok(text) = bit_array.to_string(bytes)
  bit_array.from_string(string.replace(text, old, new))
}

fn pinned(
  profile: BitArray,
  recipe: BitArray,
) -> Result(String, preview.Failure) {
  let pins = preview.Pins(digest(profile), digest(recipe))
  preview.preview(preview.example_access, pins, profile, recipe)
}

pub fn a_separately_pinned_update_uses_the_new_target_and_budget_test() -> Nil {
  let #(profile, recipe) = examples()
  let assert Ok(plan) =
    pinned(changed(profile, "300", "180"), changed(recipe, "1.3.1", "1.3.0"))
  assert string.contains(plan, "gleam_stdlib 1.3.0 -> 1.3.2")
  assert string.contains(plan, "180 seconds, 2 files")
}

pub fn matching_digests_do_not_enable_other_versions_test() -> Nil {
  let #(profile, recipe) = examples()
  assert pinned(changed(profile, "/v1", "/v2"), recipe)
    == Error(preview.VersionMismatch)
  assert pinned(
      profile,
      changed(recipe, "dependency-update/v1", "dependency-update/v2"),
    )
    == Error(preview.VersionMismatch)
  assert pinned(
      profile,
      changed(recipe, "gleam-project/v1", "gleam-project/v2"),
    )
    == Error(preview.VersionMismatch)
}

pub fn pinned_profile_cannot_expand_tools_commands_or_limits_test() -> Nil {
  let #(profile, recipe) = examples()
  list.each(
    [
      #("gleam@1.19.2", "gleam@latest"),
      #("--warnings-as-errors", "--no-print-progress"),
      #("\"test\"]", "\"test\", \"--\", \"anything\"]"),
      #("300", "0"),
      #("300", "36000"),
      #("\"max_changed_files\": 2", "\"max_changed_files\": 3"),
      #("{", "{\"access\": true,"),
    ],
    fn(change) {
      assert pinned(changed(profile, change.0, change.1), recipe)
        == Error(preview.InvalidProfile)
    },
  )
}

pub fn even_pinned_recipes_cannot_add_actions_or_drop_review_test() -> Nil {
  let #(profile, recipe) = examples()
  list.each(
    [
      #("{", "{\"command\": [\"sh\", \"-c\", \"touch marker\"],"),
      #("gleam_stdlib", "gleam_stdlib; id"),
      #("1.3.2", "latest"),
      #("1.3.2", "1.3.1"),
      #("1.3.2", "1.3.0"),
      #("{", "{\"reviewer\": \"implementer\","),
      #("manifest.toml", "../manifest.toml"),
      #("\"build\", ", ""),
      #("independent-agent", "implementer"),
      #("pull-request", "merge"),
      #("review-report", "self-approval"),
    ],
    fn(change) {
      assert pinned(profile, changed(recipe, change.0, change.1))
        == Error(preview.InvalidRecipe)
    },
  )
}
