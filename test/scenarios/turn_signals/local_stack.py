"""Local shipments and the two loopback HTTP peers of the measurement."""

import asyncio
import json
import os
import secrets
import signal
import socket
import subprocess
import sys
import time
from contextlib import asynccontextmanager, contextmanager
from pathlib import Path
from urllib.parse import unquote, urlsplit

sys.path.insert(1, str(Path(__file__).resolve().parents[1] / 'load'))

import wire
from peers import Provider
from stack import ROOT, SETTINGS, check

HOST = '127.0.0.1'
CLAIM = '/internal/v1/turns/claim'


def database(url):
    """Give psql the same local database, without credentials in argv or diagnostics."""
    try:
        db = urlsplit(url)
        if (db.scheme in ('postgres', 'postgresql') and db.hostname in (HOST, 'localhost', '::1')
                and db.username and len(db.path) > 1 and '/' not in db.path[1:]
                and not db.fragment and db.query in ('', 'sslmode=disable')):
            return {'PGHOST': db.hostname, 'PGPORT': str(db.port or 5432),
                    'PGUSER': unquote(db.username), 'PGPASSWORD': unquote(db.password or ''),
                    'PGDATABASE': unquote(db.path[1:]), 'PGSSLMODE': 'disable'}
    except ValueError:
        pass
    raise SystemExit('Set DATABASE_URL to a dedicated migrated local postgres://user:password@127.0.0.1:port/db')


def snapshot(pg):
    # Timestamp both boundaries on the same machine as the HTTP observer. The raw
    # database-wide delta includes the first stats read and the hub's background work.
    query = """
        select extract(epoch from clock_timestamp()), xact_commit + xact_rollback
        from pg_stat_database
        where datname = current_database() and current_setting('track_counts') = 'on'
    """
    result = subprocess.run(
        ['psql', '-XAtqw', '-v', 'ON_ERROR_STOP=1', '-c', query],
        env={'PATH': os.environ['PATH'], **pg}, check=False, capture_output=True, text=True, timeout=10,
    )
    check(result.returncode == 0 and result.stdout, 'cannot read pg_stat_database; check psql and track_counts')
    at, transactions = result.stdout.split('|')
    return float(at), int(transactions)


class Proxy:
    """Only engine traffic crosses this peer. Forward concurrent calls independently."""

    def __init__(self, hub):
        self.hub = hub
        self.closing = False
        self.arrivals = []
        self.idle = asyncio.Event()
        self.claims = asyncio.Queue()
        self.stops = asyncio.Queue()
        self.model_ends = asyncio.Queue()

    async def handle(self, request):
        arrived = time.monotonic()
        self.arrivals.append(time.time())
        path = request.path
        if path == CLAIM:
            self.idle.set()
        headers = {key: value for key, value in request.headers.items()
                   if key not in ('host', 'connection', 'content-length', 'transfer-encoding')}
        try:
            answer = await self.hub.request(request.method, request.target, headers, request.body)
        except (asyncio.IncompleteReadError, ConnectionError):
            # Shutting down the hub closes outstanding long polls and renewals.
            if self.closing:
                return wire.Reply(503)
            raise
        if path == CLAIM and answer.status == 200:
            claimed = time.monotonic()
            self.idle.clear()
            grant = json.loads(answer.body)
            self.claims.put_nowait((grant['turn_id'], grant['question'], claimed))
        elif path.endswith('/stopped'):
            self.stops.put_nowait((path, arrived, answer.status))
        elif path.endswith('/model-calls'):
            self.model_ends.put_nowait(path)
        return wire.Reply(answer.status, answer.body, answer.header('content-type') or 'application/json')


class Chunk:
    """One unique text, held until subscription; the end is held until Stop."""

    def __init__(self, marker):
        self.marker = marker
        self.requested = asyncio.Event()
        self.publish = asyncio.Event()
        self.finish = asyncio.Event()
        self.sent = None


class Model(Provider):
    def __init__(self, key):
        super().__init__(key, pace=0)
        self.chunk = None
        self.object = None

    async def handle(self, request):
        # The hub checks its bucket at startup. No files are used in a turn.
        if request.path == '/signals/kumonren-check':
            if request.method == 'PUT':
                self.object = request.body
                return wire.Reply()
            if request.method == 'GET' and self.object is not None:
                return wire.Reply(200, self.object, 'application/octet-stream')
            if request.method == 'DELETE':
                self.object = None
                return wire.Reply(204)
        if request.method == 'GET' and request.path == '/signals':
            return wire.Reply(200, b'<ListBucketResult><Prefix/><IsTruncated>false</IsTruncated>'
                              b'<KeyCount>0</KeyCount></ListBucketResult>', 'application/xml')
        if (request.method, request.path) != ('POST', '/v1/chat/completions'):
            return wire.Reply(404)
        if not wire.same_secret(request.headers.get('authorization'), f'Bearer {self.key}'):
            return wire.Reply(401)
        chunk = self.for_request(request.body)
        if not chunk or chunk.requested.is_set() or chunk.marker.encode() not in request.body:
            return wire.Reply(409)
        asked = json.loads(request.body)
        if not asked.get('stream'):
            return wire.Reply(400)
        return wire.Reply(200, self.blocked(asked['model'], chunk), 'text/event-stream')

    def for_request(self, body):
        return self.chunk

    async def blocked(self, model, chunk):
        yield b': ready\n\n'
        chunk.requested.set()
        await chunk.publish.wait()
        pieces = self.stream(model, [{'content': chunk.marker}], 0, 'stop')
        first = await anext(pieces)
        chunk.sent = time.monotonic()
        yield first
        # httpc can keep a chunk received with the headers until more bytes arrive.
        await asyncio.sleep(0.01)
        yield b': keep-alive\n\n'
        await chunk.finish.wait()
        async for piece in pieces:
            yield piece


@contextmanager
def shipment(app, settings, *args):
    directory = ROOT / 'apps' / app / 'build/erlang-shipment'
    check((directory / 'entrypoint.sh').is_file(), f'run gleam export erlang-shipment in apps/{app}')
    env = {key: os.environ[key] for key in ('PATH', 'HOME', 'LANG') if key in os.environ}
    with subprocess.Popen(
        ['./entrypoint.sh', 'run', *args], cwd=directory, start_new_session=True,
        env={**env, 'ERL_FLAGS': '+S 2:2', **settings}, stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ) as child:
        try:
            yield child
        finally:
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGKILL)


def address(server):
    return f'http://{HOST}:{server.sockets[0].getsockname()[1]}'


async def ready(hub, child):
    async with asyncio.timeout(30):
        while child.poll() is None:
            try:
                if (await hub.request('GET', '/healthz')).status == 200:
                    return
            except (ConnectionError, asyncio.IncompleteReadError):
                pass
            await asyncio.sleep(0.05)
    raise SystemExit('hub exited at startup; check shipment, DATABASE_URL and migrations')


@asynccontextmanager
async def stack(url, *, concurrency=1, provider_type=Model, configure=None):
    with socket.socket() as reserved:
        reserved.bind((HOST, 0))
        port = reserved.getsockname()[1]
        hub = wire.Client(HOST, port, keep=False, seconds=65)
        model = provider_type(secrets.token_hex(32))
        proxy = Proxy(hub)
        provider = await wire.serve(model.handle, HOST, 0)
    async with provider, await wire.serve(proxy.handle, HOST, 0) as observer:
        engine_key, token = secrets.token_hex(32), secrets.token_hex(32)
        # The load profile's synthetic route, prices, lease and limits, without company sign-in.
        settings = {k: v for k, v in SETTINGS.items() if k.startswith('KUMONREN_')
                    and not k.startswith('KUMONREN_OIDC_') and k != 'KUMONREN_PUBLIC_URL'}
        settings.update(
            PORT=str(port), BIND=HOST, DATABASE_URL=url, KUMONREN_TOKEN=token,
            KUMONREN_ENGINE_TOKEN=engine_key, KUMONREN_TURN_KEY=secrets.token_hex(32),
            KUMONREN_MODEL_URL=address(provider) + '/v1', KUMONREN_MODEL_KEY=model.key,
            KUMONREN_S3_URL=address(provider), KUMONREN_S3_BUCKET='signals',
            KUMONREN_S3_REGION='local', KUMONREN_S3_ACCESS_KEY=secrets.token_hex(16),
            KUMONREN_S3_SECRET_KEY=secrets.token_hex(32),
        )
        if configure is not None:
            configure(settings)
        engine = {'KUMONREN_ENGINE_TOKEN': engine_key, 'KUMONREN_HUB_URL': address(observer),
                  'KUMONREN_ENGINE_CONCURRENCY': str(concurrency)}
        model.settings = settings
        with shipment('hub', settings) as server:
            await ready(hub, server)
            with shipment('engine', engine) as worker:
                try:
                    yield hub, {'authorization': f'Bearer {token}'}, proxy, model
                    check(server.poll() is None and worker.poll() is None, 'hub or engine exited')
                finally:
                    proxy.closing = True
                    # A failed measurement must not leave the streaming handler waiting.
                    if model.chunk is not None:
                        model.chunk.publish.set()
                        model.chunk.finish.set()
