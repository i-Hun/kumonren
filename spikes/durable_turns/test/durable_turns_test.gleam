import durable_turns as d
import gleeunit

pub fn main() {
  gleeunit.main()
}

pub fn denial_test() {
  let hub = d.start()
  let request = d.Request("alice", "atlas", "k1", "payload-1")
  let assert Error(d.Denied) = d.submit(hub, "bob", request, d.Normal)
  d.kill(hub)
}
