import gleam/list
import models/providers/domain.{
  Anthropic, Azure, Bedrock, CloudRole, Gemini, Invalid, Key, OpenAi, Settings,
  Vertex,
}

pub fn each_kind_takes_its_own_settings_test() -> Nil {
  let azure = "https://work.openai.azure.com"
  let role = "arn:aws:iam::123456789012:role/models"
  use good <- list.each([
    Settings(OpenAi, "http://models.internal:8000/v1", "", "", Key),
    Settings(Anthropic, "", "", "", Key),
    Settings(Anthropic, "http://claude.internal/v1", "", "", Key),
    Settings(Gemini, "", "", "", Key),
    Settings(Bedrock, "", "eu-central-1", "", Key),
    Settings(Bedrock, "", "eu-central-1", "", CloudRole("")),
    Settings(Bedrock, "", "eu-central-1", "", CloudRole(role)),
    Settings(Azure, azure, "", "", Key),
    Settings(Azure, azure, "", "", CloudRole("")),
    Settings(Vertex, "", "europe-west1", "my-project", CloudRole("")),
  ])
  assert domain.check(good) == Ok(Nil)
}

pub fn a_wrong_setting_is_named_test() -> Nil {
  let refused = fn(settings, field) {
    assert domain.check(settings) == Error(Invalid(field))
  }
  refused(Settings(OpenAi, "", "", "", Key), "address")
  refused(Settings(OpenAi, "ftp://x", "", "", Key), "address")
  refused(Settings(OpenAi, "https://a:b@x", "", "", Key), "address")
  refused(
    Settings(Azure, "http://work.openai.azure.com", "", "", Key),
    "address",
  )
  refused(Settings(Anthropic, "ftp://x", "", "", Key), "address")
  refused(Settings(Gemini, "https://x", "", "", Key), "address")
  refused(Settings(Bedrock, "", "", "", Key), "region")
  refused(Settings(Anthropic, "", "eu", "", Key), "region")
  // It becomes a part of the name of a host.
  refused(Settings(Bedrock, "", "x.evil.example/", "", Key), "region")
  refused(Settings(Vertex, "", "eu", "", CloudRole("")), "project")
  refused(Settings(Vertex, "", "eu", "p/../q", CloudRole("")), "project")
  refused(Settings(Bedrock, "", "eu", "p", Key), "project")
  refused(Settings(Bedrock, "", "eu", "", CloudRole("admin")), "role")
  refused(Settings(Vertex, "", "eu", "p", CloudRole("arn:aws:")), "role")
  refused(Settings(Vertex, "", "eu", "p", Key), "sign_in")
  refused(Settings(OpenAi, "https://x", "", "", CloudRole("")), "sign_in")
}

/// The gateway would send the token of the cloud account to that address.
pub fn a_cloud_role_signs_in_at_azure_alone_test() -> Nil {
  use address <- list.each([
    "https://openai.azure.com.evil.example", "https://evil.example",
    "https://evilopenai.azure.com", "https://x.cloudapp.azure.com",
  ])
  assert domain.check(Settings(Azure, address, "", "", CloudRole("")))
    == Error(Invalid("address"))
  assert domain.check(Settings(Azure, address, "", "", Key)) == Ok(Nil)
}

pub fn a_name_can_stand_before_a_model_test() -> Nil {
  assert list.all(["work", "a", "aws-eu-1"], domain.is_name)
  assert !list.any(["", "-a", "A", "a/b", "a b"], domain.is_name)
}
