"""The MCP server of GitHub takes this for a GitHub Enterprise. It adds the real key
and lets through reads of one repository and the writes that publish a card."""

import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STANDIN = "Bearer gho_standin"


def upstream(repository, method, target, body=None):
    """The path at api.github.com, or None when the call is refused."""
    # Only a plain path: a scheme or a host here could send the key elsewhere.
    if not target.startswith("/") or target.startswith("//"):
        return None
    url = urllib.parse.urlsplit(target)
    path = url.path
    if ".." in path or "%" in path:
        return None
    if path == "/api/v3/search/repositories" and method == "GET":
        query = [(name, value) for name, value in urllib.parse.parse_qsl(url.query)
                 if name != "q"]
        query.insert(0, ("q", f"repo:{repository}"))
        return "/search/repositories?" + urllib.parse.urlencode(query)
    base = f"/api/v3/repos/{repository}"
    if path != base and not path.startswith(base + "/"):
        return None
    if method not in ("GET", "HEAD") and (
            url.query or not publishes(method, path[len(base):], body)):
        return None
    return path[len("/api/v3"):] + (f"?{url.query}" if url.query else "")


def publishes(method, path, body):
    """Whether this write is one that publishing a card needs."""
    if method == "PATCH":
        return path.startswith("/git/refs/heads/task-")
    if method != "POST":
        return False
    if path != "/git/refs":
        return path in ("/git/blobs", "/git/trees", "/git/commits", "/pulls")
    try:
        ref = json.loads(body)["ref"]
    except (ValueError, TypeError, KeyError):
        return False
    return isinstance(ref, str) and ref.startswith("refs/heads/task-")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """A redirect would carry the key elsewhere."""

    def redirect_request(self, *arguments):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *arguments):
        pass

    def answer(self, status, body=b"", content_type="application/json"):
        self.send_response(status)
        self.send_header("content-type", content_type)
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)
        if self.command != "GET" or status >= 400:
            path = urllib.parse.urlsplit(self.path).path
            print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), self.command, path,
                  status, flush=True)

    def forward(self):
        length = int(self.headers.get("content-length") or 0)
        body = self.rfile.read(length) if length else None
        if self.headers.get("authorization") != STANDIN:
            return self.answer(403)
        path = upstream(os.environ["REPOSITORY"], self.command, self.path, body)
        if path is None:
            return self.answer(403)
        headers = {name: self.headers[name]
                   for name in ("accept", "content-type", "x-github-api-version", "user-agent")
                   if name in self.headers}
        headers["authorization"] = f"Bearer {os.environ['GITHUB_KEY']}"
        request = urllib.request.Request("https://api.github.com" + path, data=body,
                                         headers=headers, method=self.command)
        try:
            try:
                reply = OPENER.open(request, timeout=30)
            except urllib.error.HTTPError as refused:
                reply = refused
            with reply:
                status, text = reply.status, reply.read()
                content_type = reply.headers.get("content-type", "application/json")
        except OSError:
            return self.answer(502)
        self.answer(status, text, content_type)

    do_GET = do_HEAD = do_POST = do_PATCH = do_PUT = do_DELETE = forward


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 8080), Handler).serve_forever()
