"""Offline exercise of the kind upgrade driver with recorded cluster states."""

import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


COMMAND = r'''
import hashlib
import json
import os
from pathlib import Path
import sys

cmd = Path(sys.argv[0]).name
args = sys.argv[1:]
if cmd in ('helm', 'kubectl'):
    args = args[4:]  # context and namespace
root = Path(os.environ['TEST_ROOT'])
case = os.environ['TEST_CASE']
with (root / 'calls').open('a') as log:
    print(cmd, *args, file=log)
new = (root / 'target').exists()
phase = 'new' if new else 'old'
tag = '2' if new else '1'
parts = ['hub', 'engine', 'launcher', 'migrate', 'sandbox']
images = {part: f'kumonren-{part}:{tag}' for part in parts}
if case == 'same-tag':
    images['sandbox'] = 'kumonren-sandbox:1'

def image_id(part):
    # Rebuilding the same checkout may reuse every image ID.
    return 'sha256:' + hashlib.sha256(part.encode()).hexdigest()

if cmd == 'upgrade-probe.sh':
    if case == args[0] + '-fails':
        sys.exit(1)
elif cmd == 'up.sh':
    (root / 'target').touch()
elif cmd in ('curl', 'smoke.sh'):
    pass
elif cmd == 'sleep':
    import time
    time.sleep(0.1)
elif cmd == 'docker' and args[:2] == ['image', 'inspect']:
    part = args[-1].removeprefix('kumonren-').split(':')[0]
    print(image_id(part))
elif cmd == 'helm' and args[0] == 'status':
    print(json.dumps({'version': 8 if new and case != 'same-revision' else 7,
                      'info': {'status': 'deployed'}}))
elif cmd == 'helm' and args[:2] == ['get', 'values']:
    print(json.dumps({'images': images}))
elif cmd == 'kubectl':
    match args:
        case ['get', 'namespace', 'kumonren', '-o', _]:
            print('ns-changed' if new and case == 'new-namespace' else 'ns-original')
        case ['get', 'secret', 'kumonren', '-o', _]:
            print('token')
        case ['get', 'pods', '-l', selector, '-o', 'json']:
            part = selector.split('=')[-1]
            infra = part not in parts
            pod_phase = ('new' if new and part == 'postgres' and case == 'new-postgres'
                         else 'infra' if infra else phase)
            image = images.get(part, f'{part}:test')
            pod = {'metadata': {'name': f'{part}-{pod_phase}', 'uid': f'uid-{part}-{pod_phase}'},
                   'spec': {'containers': [{'name': part, 'image': image}]},
                   'status': {'conditions': [{'type': 'Ready', 'status': 'True'}],
                              'containerStatuses': [{'name': part, 'ready': True,
                                                     'imageID': image_id(part)}]}}
            print(json.dumps({'items': [pod]}))
        case ['exec', 'deployment/postgres', *_]:
            if new and case == 'ledger-read-fails':
                sys.exit('connection to PostgreSQL lost')
            if new and case == 'invalid-ledger':
                print('not a ledger entry')
            else:
                for sql in sorted((root / 'migrations').glob('*.sql')):
                    if sql.name == '0002_new.sql' and new and case == 'missing-ledger':
                        continue
                    digest = (os.environ['TEST_LEGACY_DIGEST'] if sql.name == '0001_old.sql'
                              else hashlib.sha256(sql.read_bytes()).hexdigest())
                    if new and case == 'changed-ledger' and sql.name == '0001_old.sql':
                        digest = '0' * 64
                    print(digest, sql.name)
                if new and case == 'extra-ledger':
                    print('0' * 64, '0003_extra.sql')
        case ['port-forward', '--address', '127.0.0.1', resource, port]:
            assert resource.startswith(('pod/hub-', 'pod/provider-')), resource
            print('Forwarding from 127.0.0.1:49152 -> ' + port[1:], flush=True)
            import signal
            signal.pause()
        case _:
            sys.exit(f'unexpected kubectl: {args}')
else:
    sys.exit(f'unexpected: {cmd} {args}')
'''


class UpgradeSmoke(unittest.TestCase):
    def run_case(self, case):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            kind = root / 'deploy' / 'kind'
            kind.mkdir(parents=True)
            shutil.copy(Path(__file__).with_name('upgrade-smoke.sh'), kind)
            migrations = root / 'migrations'
            migrations.mkdir()
            sanitized = b'-- Corrected comment.\nselect 1;\n'
            (migrations / '0001_old.sql').write_bytes(sanitized)
            (migrations / '0002_new.sql').write_text('select 2;\n')
            legacy = hashlib.sha256(b'-- Original comment.\nselect 1;\n').hexdigest()
            (migrations / 'legacy-checksums').write_text(
                f'0001_old.sql {hashlib.sha256(sanitized).hexdigest()} {legacy}\n')
            (root / 'scripts').mkdir()
            shutil.copy(Path(__file__).resolve().parents[2] / 'scripts/migrate.sh', root / 'scripts')
            bin_dir = root / 'bin'
            bin_dir.mkdir()
            for directory, names in (
                (bin_dir, ('helm', 'kubectl', 'docker', 'curl', 'sleep')),
                (kind, ('upgrade-probe.sh', 'up.sh')),
                (kind.parent, ('smoke.sh',)),
            ):
                for name in names:
                    path = directory / name
                    path.write_text('#!/usr/bin/env python3\n' + COMMAND)
                    path.chmod(0o755)
            env = dict(os.environ, TEST_ROOT=tmp, TEST_CASE=case, KUBERNETES='1.32.1',
                       TEST_LEGACY_DIGEST=legacy, PATH=f'{bin_dir}:{os.environ["PATH"]}')
            result = subprocess.run(['bash', kind / 'upgrade-smoke.sh'], env=env,
                                    capture_output=True, text=True, timeout=15)
            calls = (root / 'calls').read_text().splitlines()
        return result, calls

    def test_reupgrades_with_a_legacy_ledger_digest_and_runs_api_smoke(self):
        result, calls = self.run_case('success')
        self.assertEqual(result.returncode, 0, result.stderr)
        actions = [' '.join(call.split()[:2]) for call in calls
                   if call.startswith(('upgrade-probe.sh ', 'up.sh', 'smoke.sh'))]
        self.assertEqual(actions, ['upgrade-probe.sh seed', 'up.sh', 'upgrade-probe.sh verify', 'smoke.sh'])
        hubs = [call.split()[-2] for call in calls if ' port-forward ' in call and 'pod/hub-' in call]
        self.assertEqual(hubs, ['pod/hub-old', 'pod/hub-new'])

    def test_rejects_invalid_upgrade_before_verification(self):
        for case, diagnostic in (
            ('same-revision', 'revision'), ('same-tag', 'sandbox'),
            ('new-namespace', 'namespace'), ('new-postgres', 'postgres'),
        ):
            with self.subTest(case=case):
                result, calls = self.run_case(case)
                self.assertIn(diagnostic, result.stderr)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any(c.startswith('upgrade-probe.sh verify') for c in calls))

    def test_marks_verified_ledger_mismatches_not_failed_reads(self):
        for case, marker in (
            ('extra-ledger', 'target migration ledger does not match the checkout'),
            ('missing-ledger', 'previous migration ledger entries were lost or changed'),
            ('changed-ledger', 'previous migration ledger entries were lost or changed'),
            ('invalid-ledger', None),
            ('ledger-read-fails', None),
        ):
            with self.subTest(case=case):
                result, calls = self.run_case(case)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any(c.startswith('upgrade-probe.sh verify') for c in calls))
                prefix = 'UPGRADE CHECK FAILED: '
                lines = [line for line in result.stderr.splitlines() if line.startswith(prefix)]
                self.assertEqual(lines, [prefix + marker] if marker else [])
                if not marker:
                    self.assertIn('upgrade smoke:', result.stderr)

    def test_failed_seed_prevents_upgrade(self):
        result, calls = self.run_case('seed-fails')
        self.assertTrue(any(c.startswith('upgrade-probe.sh seed') for c in calls))
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('up.sh', calls)

    def test_failed_preservation_probe_fails_the_upgrade_step(self):
        result, calls = self.run_case('verify-fails')
        self.assertTrue(any(c.startswith('upgrade-probe.sh verify') for c in calls))
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('smoke.sh', calls)
        self.assertNotIn('upgrade smoke: ok', result.stdout)


if __name__ == '__main__':
    unittest.main()
