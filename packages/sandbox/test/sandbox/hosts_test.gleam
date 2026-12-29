import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import sandbox
import sandbox/domain

fn names(text: String) -> Result(List(String), domain.InvalidHost) {
  domain.hosts(text) |> result.map(list.map(_, domain.host_name))
}

pub fn the_list_of_the_operator_is_read_test() -> Nil {
  assert names("") == Ok([])
  assert names(" pypi.org,files.pythonhosted.org, pypi.org,")
    == Ok(["pypi.org", "files.pythonhosted.org"])
  assert names("a.xn--p1ai") == Ok(["a.xn--p1ai"])
}

pub fn a_refusal_says_what_is_wrong_test() -> Nil {
  let long = string.repeat("a.", 126) <> "org"
  assert names("localhost") == Error(domain.NoDomain("localhost"))
  assert names("10.0.0.1") == Error(domain.Address("10.0.0.1"))
  assert names("a_b.org") == Error(domain.InvalidLabel("a_b.org"))
  assert names(long) == Error(domain.HostTooLong(long))
}

pub fn one_wrong_name_refuses_the_whole_list_test() -> Nil {
  let wrong = [
    "*",
    "*.pypi.org",
    "pypi.org:80",
    "https://pypi.org",
    "pypi.org/simple",
    "10.0.0.1",
    "1.1.1.1",
    "::1",
    "localhost",
    "pypi..org",
    "pypi.org.",
    "-a.org",
    "a-.org",
    "Pypi.org",
    "pypi.org files.org",
    "a_b.org",
    string.repeat("a", 64) <> ".org",
    string.repeat("a.", 126) <> "org",
  ]
  use name <- list.each(wrong)
  assert names("pypi.org," <> name) |> result.is_error
}

pub fn a_list_of_an_operation_never_adds_a_host_test() -> Nil {
  let assert Ok(ceiling) = domain.hosts("pypi.org,mirror.example.com")
  let named = fn(allowed) {
    domain.narrow(ceiling, allowed) |> list.map(domain.host_name)
  }
  assert named(None) == ["pypi.org", "mirror.example.com"]
  assert named(Some(["mirror.example.com", "evil.example.com"]))
    == ["mirror.example.com"]
  assert named(Some(["evil.example.com"])) == []
  assert named(Some([])) == []
}

pub fn a_sandbox_never_reaches_a_host_outside_the_ceiling_test() -> Nil {
  let assert Ok(ceiling) = domain.hosts("pypi.org,mirror.example.com")
  let may = fn(allowed, host) { sandbox.may_reach(ceiling, allowed, host) }
  assert may(None, "pypi.org")
  assert may(Some(["pypi.org"]), "pypi.org")
  assert !may(Some(["pypi.org"]), "mirror.example.com")
  assert !may(None, "evil.example.com")
  assert !may(Some(["evil.example.com"]), "evil.example.com")
  assert !may(Some(["pypi.org", "evil.example.com"]), "evil.example.com")
  assert !sandbox.may_reach([], None, "pypi.org")
}
