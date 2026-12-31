import launcher/replicas

pub fn the_time_has_the_six_digits_of_kubernetes_test() -> Nil {
  assert replicas.time(0) == "1970-01-01T00:00:00.000000Z"
  assert replicas.time(1_700_000_000_042) == "2023-11-14T22:13:20.042000Z"
}
