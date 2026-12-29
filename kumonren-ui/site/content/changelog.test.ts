import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { test, type TestContext } from 'node:test'
import { fileURLToPath } from 'node:url'
import { readChangelog } from './changelog.ts'

function snapshot(t: TestContext, subject: string): string {
  const root = mkdtempSync(fileURLToPath(new URL('.changelog-fixture-', import.meta.url)))
  t.after(() => rmSync(root, { recursive: true, force: true }))
  const git = (words: string[], input?: string) =>
    execFileSync('git', words, { cwd: root, input, encoding: 'utf8' }).trim()
  git(['init', '--bare', '--template=', '--initial-branch=main'])
  const tree = git(['mktree'], '')
  const ident = 'Example <example@example.test> 1767225600 +0000'
  const commit = git(
    ['hash-object', '-w', '-t', 'commit', '--stdin'],
    `tree ${tree}\nauthor ${ident}\ncommitter ${ident}\n\n${subject}\n`,
  )
  writeFileSync(join(root, 'refs/heads/main'), `${commit}\n`)
  return root
}

test('a one-commit snapshot with no tags or pull requests has an empty changelog', (t) => {
  assert.deepEqual(readChangelog(snapshot(t, 'Initial public snapshot')), [])
})

test('a named pull request is still listed when the repository has no release tags', (t) => {
  assert.deepEqual(readChangelog(snapshot(t, 'Document automation (#42)')), [
    {
      tag: '',
      date: '',
      days: [{ date: '2026-01-01', changes: [{ number: 42, title: 'Document automation' }] }],
    },
  ])
})
