"""HTTP/1.1 for the peers and the runner: a server, a client that keeps connections, and
server-sent events. The standard library has no asyncio client, and a thread for each of
1,500 people would measure Python."""

import asyncio
import contextlib
import hmac
import json
import sys
import time
import traceback
import urllib.parse
from collections.abc import AsyncIterator
from dataclasses import dataclass, field

# Mist closes an idle connection after ten seconds. Ours must not meet that moment.
IDLE_SECONDS = 5
# What a request may raise: refused, reset, cut, too late or not HTTP.
FAILURES = (OSError, EOFError, ValueError, asyncio.LimitOverrunError)


@dataclass
class Request:
    method: str
    target: str
    headers: dict
    body: bytes

    @property
    def path(self):
        return urllib.parse.urlsplit(self.target).path

    @property
    def form(self):
        return dict(urllib.parse.parse_qsl(self.body.decode()))


@dataclass
class Reply:
    """What a server answers. A body of pieces goes out chunked."""

    status: int = 200
    body: bytes | AsyncIterator[bytes] = b""
    kind: str = "application/json"


def json_reply(status, value):
    return Reply(status, json.dumps(value).encode())


def same_secret(given, wanted):
    return hmac.compare_digest((given or "").encode(), wanted.encode())


@dataclass
class Answer:
    """What a client got."""

    status: int
    headers: list = field(repr=False)
    body: bytes = field(repr=False)

    @property
    def text(self):
        return self.body.decode("utf-8", "replace")

    def header(self, name):
        return next((value for key, value in self.headers if key == name), None)

    def cookies(self):
        """The name and value of each cookie that is set and not removed."""
        for key, value in self.headers:
            if key == "set-cookie" and "max-age=0" not in value.lower():
                yield tuple(value.partition(";")[0].split("=", 1))


async def _head(reader):
    """The first line and the headers. Nothing at all is an EOFError without a part."""
    lines = (await reader.readuntil(b"\r\n\r\n")).decode("latin-1").split("\r\n")
    pairs = (line.partition(":") for line in lines[1:] if line)
    return lines[0], [(name.strip().lower(), value.strip()) for name, _, value in pairs]


async def _pieces(reader, headers, until_end):
    """The body. Without a length it lasts to the end of the connection, or is empty."""
    fields = dict(headers)
    if "chunked" in fields.get("transfer-encoding", "").lower():
        while size := int((await reader.readuntil(b"\r\n")).split(b";")[0], 16):
            yield (await reader.readexactly(size + 2))[:-2]
        while await reader.readuntil(b"\r\n") != b"\r\n":
            pass
    elif "content-length" in fields:
        if size := int(fields["content-length"]):
            yield await reader.readexactly(size)
    elif until_end:
        while piece := await reader.read(65536):
            yield piece


async def serve(handle, host, port, tls=None):
    """`handle` runs to its end even if the client goes away, as a process of ours does."""

    async def connected(reader, writer):
        try:
            keep = True
            while keep:
                line, headers = await _head(reader)
                method, target, _ = line.split(" ", 2)
                body = b"".join([piece async for piece in _pieces(reader, headers, False)])
                request = Request(method, target, dict(headers), body)
                keep = request.headers.get("connection", "").lower() != "close"
                try:
                    reply = await handle(request)
                except Exception:
                    traceback.print_exc(file=sys.stderr)
                    reply = Reply(500)
                await _send(writer, reply, keep)
        except FAILURES:
            pass
        finally:
            writer.close()

    return await asyncio.start_server(connected, host, port, ssl=tls, backlog=1024)


async def _send(writer, reply, keep):
    whole = isinstance(reply.body, bytes)
    head = [f"HTTP/1.1 {reply.status} -", f"connection: {'keep-alive' if keep else 'close'}"]
    if reply.status != 204:
        head += [f"content-type: {reply.kind}",
                 f"content-length: {len(reply.body)}" if whole else "transfer-encoding: chunked"]
    writer.write("\r\n".join([*head, "", ""]).encode())
    if whole:
        writer.write(reply.body)
    else:
        async with contextlib.aclosing(reply.body) as pieces:
            async for piece in pieces:
                writer.write(b"%x\r\n%s\r\n" % (len(piece), piece))
                await writer.drain()
        writer.write(b"0\r\n\r\n")
    await writer.drain()


class Lag:
    """How late this process is with its own work. If it is late, its times say nothing about
    whoever talks to it."""

    EVERY = 0.1

    def __init__(self):
        self.samples = []  # The moment by the clock and the seconds.

    async def watch(self):
        loop = asyncio.get_running_loop()
        while True:
            due = loop.time() + self.EVERY
            await asyncio.sleep(self.EVERY)
            self.samples.append((round(time.time(), 1), round(loop.time() - due, 4)))


class Client:
    """Opens as many connections to one server as there are requests at the same time."""

    def __init__(self, host, port, tls=None, name=None, seconds=30, keep=True):
        self.address = (host, port)
        self.tls = {"ssl": tls, "server_hostname": name} if tls else {}
        self.name = name or host
        self.seconds = seconds
        self.keep = keep
        self.idle = []
        self.opened = 0

    async def _connection(self):
        """A reader, a writer and whether they were used before."""
        while self.idle:
            reader, writer, since = self.idle.pop()
            if (time.monotonic() - since < IDLE_SECONDS and not reader.at_eof()
                    and not writer.is_closing()):
                return reader, writer, True
            writer.close()
        self.opened += 1
        return *await asyncio.open_connection(*self.address, **self.tls), False

    async def _ask(self, writer, method, target, headers, body, keep):
        lines = [f"{method} {target} HTTP/1.1", f"host: {self.name}",
                 f"connection: {'keep-alive' if keep else 'close'}",
                 *(f"{name}: {value}" for name, value in headers.items())]
        if body or method not in ("GET", "DELETE"):
            lines.append(f"content-length: {len(body)}")
        writer.write("\r\n".join([*lines, "", ""]).encode() + body)
        await writer.drain()

    async def request(self, method, target, headers=None, body=b"", seconds=None):
        body = body.encode() if isinstance(body, str) else body
        async with asyncio.timeout(seconds or self.seconds):
            while True:
                reader, writer, used = await self._connection()
                try:
                    try:
                        await self._ask(writer, method, target, headers or {}, body, self.keep)
                        line, fields = await _head(reader)
                    except (ConnectionError, asyncio.IncompleteReadError) as error:
                        # The server closed it while it was idle. A browser sends again too.
                        if used and not getattr(error, "partial", b""):
                            writer.close()
                            continue
                        raise
                    status = int(line.split(" ")[1])
                    whole = b"".join(
                        [piece async for piece in _pieces(reader, fields, status != 204)])
                except BaseException:
                    writer.close()
                    raise
                answer = Answer(status, fields, whole)
                sized = status == 204 or answer.header("content-length") is not None \
                    or answer.header("transfer-encoding") is not None
                if self.keep and sized and (answer.header("connection") or "").lower() != "close":
                    self.idle.append((reader, writer, time.monotonic()))
                else:
                    writer.close()
                return answer

    @contextlib.asynccontextmanager
    async def stream(self, target, headers):
        """The status and the server-sent events on a connection of their own."""
        async with asyncio.timeout(self.seconds):
            self.opened += 1
            reader, writer = await asyncio.open_connection(*self.address, **self.tls)
            try:
                await self._ask(writer, "GET", target, headers, b"", True)
                line, fields = await _head(reader)
            except BaseException:
                writer.close()
                raise
        try:
            status = int(line.split(" ")[1])
            yield status, Events(_pieces(reader, fields, status != 204))
        finally:
            writer.close()


class Events:
    """Gives the id and the data of each event. `retry` is what the server named last: the
    seconds until a browser connects again."""

    def __init__(self, pieces):
        self.pieces = pieces
        self.retry = None

    async def __aiter__(self):
        rest, number, data = b"", None, []
        async for piece in self.pieces:
            *lines, rest = (rest + piece).split(b"\n")
            for line in lines:
                name, _, value = line.decode().rstrip("\r").partition(":")
                value = value.removeprefix(" ")
                if name == "id":
                    number = value
                elif name == "data":
                    data.append(value)
                elif name == "retry" and value.isdigit():
                    self.retry = int(value) / 1000
                elif not name and not value and data:
                    yield number, "\n".join(data)
                    data = []
