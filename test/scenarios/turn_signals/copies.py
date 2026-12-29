#!/usr/bin/env python3
"""A writer, an events hub and ten independent Chromium readers.

Export both shipments as for run.py and install Playwright and its Chromium.
With DATABASE_URL pointing at a fresh, migrated, disposable local database:

    python3 test/scenarios/turn_signals/copies.py --disposable

Temporarily disables audit.event's journal notification trigger. No other users
or workers may share this database. Discard it afterwards: turns remain open.
"""

import argparse
import asyncio
import json
import os
import secrets
import signal
import socket
import subprocess
import time
from contextlib import contextmanager

from playwright.async_api import Error as PlaywrightError, async_playwright

import local_stack as local
from company import Turn
from proof import percentile
from stack import check

READERS = 10
PUBLICATIONS = 100
PER_SECOND = 10
P95_MS = 250
IDLE_TPS = 5
FALLBACK_SECONDS = 10


class Feed:
    """One held model call and the browser that must see exactly its output."""

    def __init__(self):
        self.turn = Turn('personal', 'copies', 'local', secrets.token_hex(16), set())
        self.marker = self.turn.marker
        self.requested = asyncio.Event()
        self.outgoing = asyncio.Queue()
        self.sent = {}
        self.incoming = asyncio.Queue()
        self.expected = []
        self.delays = []

    def publish(self, number):
        text = f'{self.marker}:{number};'
        self.expected.append(text)
        self.outgoing.put_nowait(text)

    def observed(self, kind, text):
        self.incoming.put_nowait((time.monotonic(), kind, text))

    async def prepare(self, browser, settings, root):
        # browser.new_page creates a separate cookie jar and connection pool.
        self.page = await browser.new_page()
        writer = f"http://{local.HOST}:{settings['PORT']}"
        try:
            signed_in = await self.page.request.post(
                writer + '/api/v1/browser-session', data={'token': settings['KUMONREN_TOKEN']})
        except PlaywrightError:
            raise AssertionError('browser sign-in request failed') from None
        check(signed_in.status == 200, f'browser sign-in: HTTP {signed_in.status}')
        await self.page.route(root, lambda route: route.fulfill(
            content_type='text/html', body='<!doctype html><main></main>'))
        await self.page.goto(root)
        self.page.on('framenavigated', lambda _: self.observed('navigation', None))
        self.page.on('pageerror', lambda _: self.observed('page error', None))
        await self.page.expose_function('observed', self.observed)

    async def subscribe(self):
        await self.page.evaluate('''turn => {
            const main = document.querySelector('main');
            const source = new EventSource(`/api/v1/turns/${turn}/events`);
            let opens = 0, sequence = 0, failed = false;
            window.healthy = () => !failed && opens === 1 && source.readyState === EventSource.OPEN;
            source.onopen = () => opens++;
            source.onerror = () => { failed = true; window.observed('error', null); };
            source.onmessage = message => {
                const event = JSON.parse(message.data);
                sequence++;
                if (event.turn_id !== turn || event.sequence !== sequence ||
                    message.lastEventId !== String(sequence) ||
                    (sequence === 1) !== (event.kind === 'turn.opened')) failed = true;
                if (event.kind === 'reply.text') main.append(event.text);
                if (sequence === 1 || event.kind === 'reply.text')
                    window.observed(event.kind, event.text ?? null);
            };
        }''', self.turn.turn_id)
        _, kind, _ = await self.incoming.get()
        check(kind == 'turn.opened' and await self.page.evaluate('healthy()'),
              'reader did not open its turn at sequence one')

    async def receive(self):
        while len(self.delays) < len(self.expected):
            at, kind, text = await self.incoming.get()
            check(kind == 'reply.text' and text == self.expected[len(self.delays)],
                  'browser error, navigation, duplicate or out-of-order text')
            check(text in self.sent and at >= self.sent[text], 'text arrived before publication')
            self.delays.append((at - self.sent[text]) * 1000)

    async def verify(self):
        check(await self.page.evaluate('healthy()'), 'stream reconnected, failed or skipped an event')
        check(await self.page.locator('main').inner_text() == ''.join(self.expected), 'wrong rendered reply')
        check(self.incoming.empty() and len(self.delays) == len(self.expected), 'unexpected event count')


class Model(local.Model):
    def __init__(self, key):
        super().__init__(key)
        self.feeds = [Feed() for _ in range(READERS)]

    def for_request(self, body):
        matches = [feed for feed in self.feeds if feed.marker.encode() in body]
        return matches[0] if len(matches) == 1 else None

    async def blocked(self, model, feed):
        yield b': ready\n\n'
        feed.requested.set()
        while (text := await feed.outgoing.get()) is not None:
            piece = await anext(self.stream(model, [{'content': text}], 0, 'stop'))
            feed.sent[text] = time.monotonic()
            yield piece
            await asyncio.sleep(0.01)
            yield b': keep-alive\n\n'


async def submit(hub, auth, proxy, feeds):
    pending = {feed.turn.question: feed.turn for feed in feeds}
    for turn in pending.values():
        path = f'/api/v1/sessions/{turn.name}/messages'
        headers = {**auth, 'idempotency-key': turn.key, 'content-type': 'application/json'}
        reply = await hub.request('POST', path, headers, json.dumps({'text': turn.question}))
        check(reply.status == 202, f'send: HTTP {reply.status}')
    while pending:
        turn_id, question, _ = await proxy.claims.get()
        check(question in pending, 'unexpected claim; use a fresh dedicated database')
        pending.pop(question).turn_id = turn_id
    check(len({feed.turn.turn_id for feed in feeds}) == READERS, 'duplicate turn id')
    await asyncio.gather(*(feed.requested.wait() for feed in feeds))


async def idle(pg):
    # Let startup traffic and the first lease renewal reach the stats collector.
    await asyncio.sleep(6)
    start, before = await asyncio.to_thread(local.snapshot, pg)
    await asyncio.sleep(10)
    end, after = await asyncio.to_thread(local.snapshot, pg)
    check(end - start >= 10 and after >= before, 'invalid idle statistics window')
    return (after - before) / (end - start)


def trigger(pg, enabled):
    action = 'enable' if enabled else 'disable'
    sql = f"set lock_timeout = '2s'; alter table audit.event {action} trigger journal_appended;"
    result = subprocess.run(['psql', '-XAtqw', '-v', 'ON_ERROR_STOP=1', '-c', sql],
                            env={'PATH': os.environ['PATH'], **pg}, capture_output=True, timeout=5)
    check(result.returncode == 0, f'could not {action} journal_appended')


@contextmanager
def without_notification(pg):
    # Synchronous, bounded DDL: cancellation cannot race a background disable.
    try:
        trigger(pg, False)
        yield
    finally:
        trigger(pg, True)


async def measure(pg, feeds, proxy):
    baseline = await idle(pg)
    async with asyncio.timeout(5):
        await asyncio.gather(*(feed.subscribe() for feed in feeds))
    subscribed = await idle(pg)
    await asyncio.gather(*(feed.verify() for feed in feeds))
    extra = (subscribed - baseline) / READERS
    check(proxy.model_ends.empty(), 'a model call ended during the idle windows')

    start = time.monotonic()
    for number in range(PUBLICATIONS):
        await asyncio.sleep(max(0, start + number / PER_SECOND - time.monotonic()))
        feeds[number % READERS].publish(number)
    async with asyncio.timeout(5):
        await asyncio.gather(*(feed.receive() for feed in feeds))
    await asyncio.gather(*(feed.verify() for feed in feeds))
    delays = [delay for feed in feeds for delay in feed.delays]
    check(len(delays) == PUBLICATIONS, 'missing publications')
    p95 = percentile(delays, 95)
    print(json.dumps({'readers': READERS, 'received': len(delays), 'publications_per_second': PER_SECOND,
                      'p95_ms': p95, 'baseline_tps': baseline, 'subscribed_tps': subscribed,
                      'extra_tps_per_reader': extra}), flush=True)

    with without_notification(pg):
        async with asyncio.timeout(FALLBACK_SECONDS):
            feeds[0].publish('fallback')
            await feeds[0].receive()
    fallback = feeds[0].delays[-1]
    await asyncio.gather(*(feed.verify() for feed in feeds))
    print(json.dumps({'fallback_ms': fallback}), flush=True)
    check(proxy.model_ends.empty() and proxy.claims.empty(), 'model ended or another turn was claimed')
    check(p95 <= P95_MS, 'publish-to-browser p95 exceeds 250 ms')
    check(extra <= IDLE_TPS, 'more than five additional idle transactions/s per reader')
    check(fallback <= FALLBACK_SECONDS * 1000, 'missed notification took more than ten seconds')


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--disposable', action='store_true', required=True,
                        help='confirm exclusive use of a disposable local database for trigger changes')
    parser.parse_args()
    url = os.environ.get('DATABASE_URL', '')
    pg = local.database(url)
    async with asyncio.timeout(150), async_playwright() as playwright:
        browser = await playwright.chromium.launch()
        try:
            async with local.stack(url, concurrency=READERS, provider_type=Model) as (hub, auth, proxy, model):
                with socket.socket() as reserved:
                    reserved.bind((local.HOST, 0))
                    port = reserved.getsockname()[1]
                reader = local.wire.Client(local.HOST, port, keep=False)
                root = f'http://{local.HOST}:{port}/'
                with local.shipment('hub', dict(model.settings, PORT=str(port)), 'events') as child:
                    await local.ready(reader, child)
                    await asyncio.gather(*(feed.prepare(browser, model.settings, root) for feed in model.feeds))
                    try:
                        async with asyncio.timeout(60):
                            await submit(hub, auth, proxy, model.feeds)
                            await measure(pg, model.feeds, proxy)
                        check(child.poll() is None, 'events hub exited')
                    finally:
                        proxy.closing = True
                        for feed in model.feeds:
                            feed.outgoing.put_nowait(None)
        finally:
            await browser.close()


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    asyncio.run(main())
