#!/usr/bin/env python3
"""Measure turn signals locally, before and after a change (Python 3.11+, psql).

From the repository root with DATABASE_URL exported for a dedicated, migrated
local database (postgres://user:password@127.0.0.1:5432/db), no other workers:

    (cd apps/hub && gleam export erlang-shipment)
    (cd apps/engine && gleam export erlang-shipment)
    python3 test/scenarios/turn_signals/run.py

Leaves the synthetic conversations in that database. One JSON line per sample;
a missed p95 target is a measurement, not a reason to interrupt the run.
"""

import asyncio
import json
import os
import random
import secrets
import signal
import time
from datetime import datetime

import local_stack
from company import Turn
from proof import percentile
from stack import check

SAMPLES = 20
LIMIT_MS = 250


async def receive_text(hub, auth, turn_id, chunk, rng):
    path = f'/api/v1/turns/{turn_id}/events'
    async with hub.stream(path, {**auth, 'accept': 'text/event-stream'}) as (status, events):
        check(status == 200, f'event subscription: HTTP {status}')
        async for _, data in events:
            received = time.time()
            event = json.loads(data)
            check(event['turn_id'] == turn_id, 'event of another turn')
            if event['kind'] == 'turn.opened':
                # Proof of a live stream, not just response headers. Vary the
                # phase relative to the watcher before sending any model text.
                await asyncio.sleep(rng.uniform(0, 0.5))
                chunk.publish.set()
            elif event['kind'] == 'reply.text':
                check(chunk.sent is not None and event['text'] == chunk.marker, 'wrong text event')
                # As in load/streams.py: the journal timestamp, not model or
                # HTTP request time. PostgreSQL and the reader share a clock.
                published = datetime.fromisoformat(event['created_at']).timestamp()
                check(published <= received, 'event timestamp is in the future')
                return (received - published) * 1000
    raise AssertionError('stream ended before the controlled reply.text')


async def sample(hub, auth, proxy, model, rng):
    turn = Turn('personal', 'signals', 'local', secrets.token_hex(16), set())
    session = f'/api/v1/sessions/{turn.name}'
    headers = {**auth, 'idempotency-key': turn.key, 'content-type': 'application/json'}
    body = json.dumps({'text': turn.question})
    chunk = model.chunk = local_stack.Chunk(turn.marker)
    async with asyncio.timeout(45):
        # A single worker is back asking for work. Do not wait for a 204:
        # an idle claim could itself be a long poll.
        await proxy.idle.wait()
        await asyncio.sleep(rng.uniform(0, 1))
        sent = time.monotonic()
        receipt = await hub.request('POST', session + '/messages', headers, body)
        check(receipt.status == 202, f'send: HTTP {receipt.status}')
        turn_id, question, claimed = await proxy.claims.get()
        check(question == turn.question and claimed >= sent, 'unexpected claim; use a dedicated DB')
        await chunk.requested.wait()
        text_ms = await receive_text(hub, auth, turn_id, chunk, rng)

        # Spread Stop across the entire renewal period. The provider cannot
        # finish or let the engine discover Stop from a normal model reply.
        await asyncio.sleep(rng.uniform(0, 5))
        path = f'{session}/turns/{turn_id}/stop'
        stopping = time.monotonic()
        reply = await hub.request('POST', path, auth)
        check(reply.status == 200 and json.loads(reply.body)['state'] in ('stopping', 'stopped'),
              f'Stop refused: HTTP {reply.status}')
        internal = f'/internal/v1/turns/{turn_id}'
        report_path, observed, status = await proxy.stops.get()
        check(report_path == internal + '/stopped' and observed >= stopping and status == 200,
              'missing engine confirmation of this Stop')
        check(proxy.model_ends.empty(), 'model call ended before the engine reported Stop')
        chunk.finish.set()
        check(await proxy.model_ends.get() == internal + '/model-calls', 'unexpected model call')
        return {'send_claim': (claimed - sent) * 1000, 'stop_report': (observed - stopping) * 1000,
                'published_sse': text_ms}


def idle_summary(start, end, arrivals):
    since, before = start
    until, after = end
    check(until - since >= 30 and after >= before, 'invalid idle statistics window')
    return {'seconds': until - since, 'engine_http': sum(since <= at < until for at in arrivals),
            'pg_transactions': after - before}


async def idle(pg, proxy):
    async with asyncio.timeout(30):
        await proxy.idle.wait()
    # Let the warm turn settle and its backend statistics reach PostgreSQL.
    await asyncio.sleep(2)
    proxy.arrivals.clear()
    start = await asyncio.to_thread(local_stack.snapshot, pg)
    await asyncio.sleep(30)
    end = await asyncio.to_thread(local_stack.snapshot, pg)
    check(proxy.claims.empty(), 'engine claimed work during the idle window')
    print(json.dumps({'idle': idle_summary(start, end, proxy.arrivals)}), flush=True)


def report(samples):
    summary = {}
    for name in samples[0]:
        p95 = percentile([sample[name] for sample in samples], 95)
        summary[name] = {'p95_ms': p95, 'limit_ms': LIMIT_MS, 'within_limit': p95 <= LIMIT_MS}
    print(json.dumps({'samples': len(samples), 'summary': summary}), flush=True)


async def main():
    url = os.environ.get('DATABASE_URL', '')
    pg = local_stack.database(url)
    # Repeat the same random phase schedule in both checkouts.
    rng = random.Random(464)
    async with local_stack.stack(url) as (hub, auth, proxy, model):
        await sample(hub, auth, proxy, model, rng)  # warm every path, excluded from p95
        await idle(pg, proxy)
        samples = []
        for number in range(1, SAMPLES + 1):
            values = await sample(hub, auth, proxy, model, rng)
            samples.append(values)
            print(json.dumps({'sample': number, 'ms': values}), flush=True)
        report(samples)


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    asyncio.run(main())
