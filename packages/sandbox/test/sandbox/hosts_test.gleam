import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import sandbox
import sandbox/host_rules

fn names(text: String) -> Result(List(String), host_rules.InvalidHost) {
  host_rules.hosts(text) |> result.map(list.map(_, host_rules.host_name))
}

pub fn the_list_of_the_operator_is_read_test() -> Nil {
  assert names("") == Ok([])
  assert names(" pypi.org,files.pythonhosted.org, pypi.org,")
    == Ok(["pypi.org", "files.pythonhosted.org"])
  assert names("a.xn--p1ai") == Ok(["a.xn--p1ai"])
}

pub fn a_refusal_says_what_is_wrong_test() -> Nil {
  let long = string.repeat("a.", 126) <> "org"
  assert names("localhost") == Error(host_rules.NoDomain("localhost"))
  assert names("10.0.0.1") == Error(host_rules.Address("10.0.0.1"))
  assert names("a_b.org") == Error(host_rules.InvalidLabel("a_b.org"))
  assert names(long) == Error(host_rules.HostTooLong(long))
  assert names("*.org") == Error(host_rules.WideWildcard("*.org"))
  assert names("a.org:0") == Error(host_rules.InvalidPort("a.org:0"))
}

pub fn one_wrong_name_refuses_the_whole_list_test() -> Nil {
  let wrong = [
    "*:80",
    "*:8443",
    "private:*",
    "*.*",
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
    "127.0x1",
    "0x7f.0x1",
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
  let assert Ok(ceiling) = host_rules.hosts("pypi.org,mirror.example.com")
  let named = fn(allowed) {
    host_rules.narrow(ceiling, allowed) |> list.map(host_rules.host_name)
  }
  assert named(None) == ["pypi.org", "mirror.example.com"]
  assert named(Some(["mirror.example.com", "evil.example.com"]))
    == ["mirror.example.com"]
  assert named(Some(["evil.example.com"])) == []
  assert named(Some([])) == []
}

pub fn a_sandbox_never_reaches_a_host_outside_the_ceiling_test() -> Nil {
  let assert Ok(ceiling) = host_rules.hosts("pypi.org,mirror.example.com")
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
  let assert Ok(ceiling) = host_rules.hosts("*.example.com,*.example.org:8443")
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
  assert host_rules.both(one, other) == Some(["a.example.com"])
  assert host_rules.both(other, one) == Some(["a.example.com"])
  assert host_rules.both(one, one) == one
  let assert Ok(ceiling) = host_rules.hosts("a.example.com,*.example.org")
  let narrowed = fn(names) {
    host_rules.narrow(ceiling, Some(names)) |> list.map(host_rules.host_name)
  }
  assert narrowed(["*.example.com", "x.example.org"])
    == ["a.example.com", "x.example.org"]
  assert narrowed(["*.example.net", "junk"]) == []
}

pub fn only_the_operator_makes_a_host_private_test() -> Nil {
  let text = "private:git.corp.example:8443,pypi.org,private:pypi.org"
  let assert Ok(ceiling) = host_rules.hosts(text)
  let private = fn(hosts) {
    list.map(hosts, fn(host) {
      #(host_rules.host_name(host), host_rules.is_private(host))
    })
  }
  assert private(ceiling)
    == [#("git.corp.example:8443", True), #("pypi.org", True)]
  assert private(host_rules.narrow(ceiling, Some(["git.corp.example:8443"])))
    == [#("git.corp.example:8443", True)]
  let assert Ok(wide) = host_rules.hosts("*.example.com")
  assert private(host_rules.narrow(wide, Some(["a.example.com"])))
    == [#("a.example.com", False)]
  assert sandbox.may_reach(ceiling, None, "git.corp.example:8443")
  assert host_rules.names(text)
    == Error(host_rules.PrivateNotHere("git.corp.example"))
  assert host_rules.hosts("private:*.corp.example")
    == Error(host_rules.PrivateNotHere("private:*.corp.example"))
}

pub fn a_private_host_within_a_wildcard_is_there_once_test() -> Nil {
  let text = "*.example.com,private:wiki.example.com"
  let assert Ok(ceiling) = host_rules.hosts(text)
  let narrowed = fn(allowed) {
    host_rules.narrow(ceiling, allowed)
    |> list.map(fn(host) {
      #(host_rules.host_name(host), host_rules.is_private(host))
    })
  }
  let both = [#("*.example.com", False), #("wiki.example.com", True)]
  assert narrowed(None) == both
  assert narrowed(Some(["*.example.com"])) == both
  assert narrowed(Some(["*.example.com", "wiki.example.com"])) == both
  assert narrowed(Some(["wiki.example.com"])) == [#("wiki.example.com", True)]
  assert narrowed(Some(["a.example.com"])) == [#("a.example.com", False)]
  assert sandbox.may_be_private(ceiling, "wiki.example.com")
  assert !sandbox.may_be_private(ceiling, "a.example.com")
  assert !sandbox.may_be_private(ceiling, "wiki.example.com:8443")
}

pub fn a_host_written_twice_is_there_once_test() -> Nil {
  assert names("pypi.org,pypi.org:443") == Ok(["pypi.org"])
}

pub fn a_star_is_every_name_on_the_ports_of_the_web_test() -> Nil {
  let assert Ok(every) = sandbox.hosts("*,private:git.corp.example")
  assert names("*") == Ok(["*"])
  let reached = [
    "a.example", "deep.a.example", "a.example:80", "git.corp.example",
  ]
  use host <- list.each(reached)
  assert sandbox.may_reach(every, None, host)
  let closed = [
    "a.example:8443", "a.example:22", "*", "localhost", "1.1.1.1", "::1",
    "169.254.169.254:80",
  ]
  use host <- list.each(closed)
  assert !sandbox.may_reach(every, None, host)
}

/// The proxy for public addresses refuses a name that leads to a private one, so
/// only the exact names of the operator go to the other.
pub fn a_star_makes_no_host_private_test() -> Nil {
  let assert Ok(every) = sandbox.hosts("*,private:git.corp.example")
  assert sandbox.may_be_private(every, "git.corp.example")
  assert !sandbox.may_be_private(every, "other.corp.example")
  assert !sandbox.may_be_private(every, "git.corp.example:80")
}

pub fn a_list_narrows_a_star_and_a_star_narrows_nothing_test() -> Nil {
  let assert Ok(every) = sandbox.hosts("*")
  let assert Ok(few) = sandbox.hosts("pypi.org,a.example:8443")
  assert sandbox.may_reach(every, Some(["pypi.org"]), "pypi.org")
  assert !sandbox.may_reach(every, Some(["pypi.org"]), "hex.pm")
  assert !sandbox.may_reach(every, Some([]), "pypi.org")
  assert sandbox.may_reach(few, Some(["*"]), "pypi.org")
  assert !sandbox.may_reach(few, Some(["*"]), "hex.pm")
  // It names two ports.
  assert !sandbox.may_reach(few, Some(["*"]), "a.example:8443")
  assert sandbox.both(Some(["*"]), Some(["pypi.org", "a.example:80"]))
    == Some(["pypi.org", "a.example:80"])
  assert sandbox.both(Some(["*"]), Some(["*"])) == Some(["*"])
}

pub fn a_domain_may_only_look_like_a_number_test() -> Nil {
  assert names("example.0xteam") == Ok(["example.0xteam"])
}
