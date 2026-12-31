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
  assert names("*.org") == Error(domain.WideWildcard("*.org"))
  assert names("a.org:0") == Error(domain.InvalidPort("a.org:0"))
}

pub fn one_wrong_name_refuses_the_whole_list_test() -> Nil {
  let wrong = [
    "*",
    "*.org",
    "a.*.org",
    "*pypi.org",
    "*.*.pypi.org",
    "pypi.org:",
    "pypi.org:080",
    "pypi.org:+80",
    "pypi.org:65536",
    "pypi.org:80:80",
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

pub fn a_port_and_a_wildcard_are_read_test() -> Nil {
  assert names("*.example.com,git.example.com:8443,pypi.org:443")
    == Ok(["*.example.com", "git.example.com:8443", "pypi.org"])
}

pub fn a_wildcard_stands_for_one_label_on_its_port_test() -> Nil {
  let assert Ok(ceiling) = domain.hosts("*.example.com,*.example.org:8443")
  let may = fn(host) { sandbox.may_reach(ceiling, None, host) }
  assert may("a.example.com")
  assert may("a.example.com:443")
  assert may("a.example.org:8443")
  assert !may("example.com")
  assert !may("a.b.example.com")
  assert !may("aexample.com")
  assert !may("a.example.com:8443")
  assert !may("a.example.org")
  assert !may("*.example.com")
}

pub fn two_lists_share_the_narrower_rule_test() -> Nil {
  let one = Some(["*.example.com", "pypi.org:8443"])
  let other = Some(["a.example.com", "b.c.example.com", "pypi.org"])
  assert domain.both(one, other) == Some(["a.example.com"])
  assert domain.both(other, one) == Some(["a.example.com"])
  assert domain.both(one, one) == one
  let assert Ok(ceiling) = domain.hosts("a.example.com,*.example.org")
  let narrowed = fn(names) {
    domain.narrow(ceiling, Some(names)) |> list.map(domain.host_name)
  }
  assert narrowed(["*.example.com", "x.example.org"])
    == ["a.example.com", "x.example.org"]
  assert narrowed(["*.example.net", "junk"]) == []
}
