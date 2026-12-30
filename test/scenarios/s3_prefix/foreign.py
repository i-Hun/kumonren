"""Seed and check foreign objects using an independent S3 client (curl)."""

from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import subprocess
import sys
import urllib.parse
import xml.etree.ElementTree as xml


def main():
    action, config, bucket, *prefix = sys.argv[1:]

    def curl(*args, data=None):
        return subprocess.run(
            ['curl', '--disable', '--silent', '--show-error', '--fail', '--max-time', '30',
             '--config', config, *args], input=data, stdout=subprocess.PIPE, check=True,
        ).stdout

    if action == 'list':
        parameters = {'list-type': '2', 'max-keys': '1000', 'prefix': ''.join(prefix)}
        while True:
            query = urllib.parse.urlencode(sorted(parameters.items()))
            reply = xml.fromstring(curl(f'{bucket}?{query}'))
            for key in reply.findall('{*}Contents/{*}Key'):
                print(key.text)
            if reply.findtext('{*}IsTruncated') == 'false':
                return
            token = reply.findtext('{*}NextContinuationToken')
            if not token or token == parameters.get('continuation-token'):
                raise RuntimeError('Garage returned a truncated list without a new token')
            parameters['continuation-token'] = token

    def foreign(key):
        url = f'{bucket}/{urllib.parse.quote(key)}'
        expected = b'foreign\x00' + key.encode() + b'\xff\n'
        if action == 'delete':
            curl('--request', 'DELETE', url)
        elif action == 'seed':
            curl('--request', 'PUT', '--data-binary', '@-', '--header',
                 'x-amz-content-sha256: ' + sha256(expected).hexdigest(), url, data=expected)
        elif curl(url) != expected:
            raise AssertionError(f'foreign object changed: {key}')

    if action not in ('seed', 'check', 'delete'):
        raise ValueError(action)
    with ThreadPoolExecutor(max_workers=16) as pool:
        for _ in pool.map(foreign, sys.stdin.read().splitlines()):
            pass


if __name__ == '__main__':
    main()
