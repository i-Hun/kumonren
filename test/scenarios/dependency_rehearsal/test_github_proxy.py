"""Offline checks of what github_proxy.py lets through: python3 -m unittest."""

import unittest

from github_proxy import upstream


class PathRules(unittest.TestCase):
    def test_the_repository_and_below_it_pass_without_the_prefix(self):
        for method, path in [("GET", "/api/v3/repos/shop/prices"),
                             ("POST", "/api/v3/repos/shop/prices/pulls"),
                             ("GET", "/api/v3/repos/shop/prices/contents/a?ref=main")]:
            self.assertEqual(upstream("shop/prices", method, path), path[len("/api/v3"):])

    def test_the_writes_of_a_publication_pass(self):
        base = "/api/v3/repos/shop/prices"
        for method, path, body in [
                ("POST", "/git/blobs", b"{}"),
                ("POST", "/git/trees", b"{}"),
                ("POST", "/git/commits", b"{}"),
                ("POST", "/git/refs", b'{"ref": "refs/heads/task-1", "sha": "a"}'),
                ("PATCH", "/git/refs/heads/task-1", b'{"sha": "a"}'),
                ("POST", "/pulls", b"{}")]:
            self.assertEqual(upstream("shop/prices", method, base + path, body),
                             "/repos/shop/prices" + path, (method, path))

    def test_a_target_that_is_not_a_plain_path_is_refused(self):
        path = "/api/v3/repos/shop/prices"
        for target in ["http://.example.net" + path, "https://api.github.com" + path,
                       "//example.net" + path, "http:" + path, path[1:], "*"]:
            self.assertIsNone(upstream("shop/prices", "GET", target), target)

    def test_every_other_write_is_refused(self):
        base = "/api/v3/repos/shop/prices"
        for method, path, body in [
                ("PATCH", "", b'{"private": false}'),
                ("POST", "/transfer", b"{}"),
                ("POST", "/forks", b"{}"),
                ("PUT", "/contents/a", b"{}"),
                ("PATCH", "/git/refs/heads/main", b"{}"),
                ("PATCH", "/pulls/1", b"{}"),
                ("POST", "/git/refs", b'{"ref": "refs/heads/main"}'),
                ("POST", "/git/refs", b'{"ref": "refs/tags/task-1"}'),
                ("POST", "/git/refs", b'{"ref": 1}'),
                ("POST", "/git/refs", b'["refs/heads/task-1"]'),
                ("POST", "/git/refs", b"not json"),
                ("POST", "/git/refs", None),
                ("POST", "/git/refs?ref=refs/heads/main", b'{"ref": "refs/heads/task-1"}')]:
            self.assertIsNone(upstream("shop/prices", method, base + path, body),
                              (method, path, body))

    def test_a_search_is_confined_to_the_repository(self):
        self.assertEqual(
            upstream("shop/prices", "GET", "/api/v3/search/repositories?q=user%3Ax&per_page=5"),
            "/search/repositories?q=repo%3Ashop%2Fprices&per_page=5")

    def test_everything_else_is_refused(self):
        for method, path in [("GET", "/api/graphql"),
                             ("GET", "/api/v3/repos/shop/prices-old"),
                             ("GET", "/api/v3/repos/shop/other"),
                             ("GET", "/api/v3/repos/shop/prices/../other"),
                             ("GET", "/api/v3/repos/shop/prices/%2e%2e/other"),
                             ("PUT", "/api/v3/repos/shop/prices/pulls/1/merge"),
                             ("PUT", "/api/v3/repos/shop/prices/pulls/1/merge/"),
                             ("POST", "/api/v3/repos/shop/prices/merges"),
                             ("DELETE", "/api/v3/repos/shop/prices/git/refs/heads/a"),
                             ("POST", "/api/v3/search/repositories?q=a"),
                             ("GET", "/repos/shop/prices")]:
            self.assertIsNone(upstream("shop/prices", method, path), (method, path))


if __name__ == "__main__":
    unittest.main()
