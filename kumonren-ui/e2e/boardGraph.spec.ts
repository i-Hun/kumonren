import { join } from 'node:path'
import type { Page } from '@playwright/test'
import { expect, test } from './fixtures'
import type { BoardCard } from '../app/utils/boardMoves'

const board = '/api/v1/teams/ops/board'
const url = '/app/teams/ops/board?tag=reports'
const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true })
const card = (page: Page, name: string) => page.getByRole('article', { name, exact: true })

function task(id: string, title: string, waits_for: string[] = []): BoardCard {
  return {
    id,
    title,
    waits_for,
    model: null,
    model_source: null,
    status: waits_for.length ? 'todo' : 'ready',
    assignee: 'agent',
    revision: 0,
    assignment: 1,
    block: null,
    review_required: false,
    comment_count: 0,
    priority: 'normal',
  }
}

async function shot(page: Page, name: string) {
  if (process.env.GRAPH_SHOTS)
    await page.screenshot({ path: join(process.env.GRAPH_SHOTS, `${name}.png`) })
}

// Keep the graph and the clock real, with a repeatable board even for the large case.
async function open(page: Page, tasks: BoardCard[], graph = true) {
  const responses = {
    me: { person: { id: 'p1', name: 'Ann' }, administrator: false, form_key: 'key' },
    agents: { teams: ['ops'], models: [], agents: [] },
    'team-profiles': { teams: [{ slug: 'ops', name: 'ops', mark: 'users', may_edit: false }] },
    sessions: { sessions: [], active: [], next_cursor: null },
    spend: { warnings: [] },
    'teams/ops/board/model': { model: null, can_edit: false, models: [] },
    'wiki/settings': { installation: { enabled: false } },
  }
  for (const [path, json] of Object.entries(responses))
    await page.route(new RegExp(`/api/v1/${path}(\\?|$)`), (route) => route.fulfill({ json }))
  await page.route(`**${board}`, (route) => route.fulfill({ json: { tasks } }))
  await page.route(`**${board}/model`, (route) => {
    if (route.request().method() !== 'GET') return route.fallback()
    return route.fulfill({ json: { model: null, models: ['writer-2'], can_edit: true } })
  })
  await page.goto(graph ? `${url}&view=graph` : url)
}

const report = () => [
  { ...task('a', 'Research'), model: 'writer-2' },
  task('b', 'Draft', ['a']),
  task('c', 'Publish', ['a', 'b']),
  task('d', 'Check figures'),
]

test('draw a dependency, remove it with the keyboard and show both refusal reasons', async ({
  page,
  refusals,
}) => {
  const tasks = report()
  const draft = tasks[1]!
  const actions: unknown[] = []
  await page.route(`**${board}/*/actions`, async (route) => {
    const request = route.request()
    const path = new URL(request.url()).pathname
    const body = request.postDataJSON()
    actions.push([path, body])
    if (path === `${board}/b/actions`) {
      draft.waits_for = body.action === 'link' ? ['a', 'd'] : ['a']
      return route.fulfill({ json: { task: draft, replayed: false } })
    }
    refusals.push(`409 ${path}`)
    return route.fulfill({
      status: 409,
      json: { error: path === `${board}/a/actions` ? 'cycle' : 'not_allowed' },
    })
  })
  await open(page, tasks, false)
  await expect(page.getByRole('link', { name: 'Draft', exact: true })).toBeVisible()
  await expect(button(page, 'Graph')).toBeVisible()
  await button(page, 'Graph').click()
  await expect(page).toHaveURL(`${url}&view=graph`)
  await page.reload()
  await expect(button(page, 'Graph')).toHaveAttribute('aria-pressed', 'true')
  await button(page, 'Link from Check figures').dragTo(card(page, 'Draft'))
  const remove = button(page, 'Remove Check figures → Draft')
  await expect(remove).toBeVisible()
  await remove.press('Enter')
  await expect(remove).toBeHidden()
  await button(page, 'Link from Publish').press('Enter')
  await button(page, 'Link to Research').press('Enter')
  await expect(page.getByRole('alert')).toContainText('cannot wait for itself')
  tasks[3]!.status = 'running'
  await expect(card(page, 'Check figures')).toContainText('running')
  await button(page, 'Link from Research').press('Enter')
  await button(page, 'Link to Check figures').press('Enter')
  await expect(page.getByRole('alert')).toContainText('does not allow this')
  expect(actions).toEqual([
    [`${board}/b/actions`, { action: 'link', waits_for: ['d'] }],
    [`${board}/b/actions`, { action: 'unlink', waits_for: ['d'] }],
    [`${board}/a/actions`, { action: 'link', waits_for: ['c'] }],
    [`${board}/d/actions`, { action: 'link', waits_for: ['a'] }],
  ])
})

test('a poll moving the dragged card must not turn the next Link click into a POST', async ({
  page,
}) => {
  const tasks = report()
  const actions: unknown[] = []
  await page.route(`**${board}/*/actions`, (route) => {
    actions.push(route.request().postDataJSON())
    return route.fulfill({ json: { task: tasks[3], replayed: false } })
  })
  await open(page, tasks)
  const handle = button(page, 'Link from Research')
  await handle.hover()
  await page.mouse.down()
  await card(page, 'Draft').hover()
  tasks[0]!.waits_for = ['d']
  await expect(
    page
      .locator('section')
      .filter({ has: page.getByRole('heading', { name: /^Step 2/ }) })
      .getByRole('article', { name: 'Research' }),
  ).toBeVisible()
  await page.mouse.up()

  await button(page, 'Link from Check figures').click()
  await page.waitForResponse(`**${board}`)
  expect(actions).toEqual([])
  await expect(button(page, 'Link to Draft')).toBeVisible()
})

test('a poll replacing the card under a stationary pointer cancels the drag', async ({ page }) => {
  const tasks = report()
  const draft = tasks[1]!
  const actions: unknown[] = []
  await page.route(`**${board}/*/actions`, (route) => {
    const request = route.request()
    const path = new URL(request.url()).pathname
    actions.push([path, request.postDataJSON()])
    if (path === `${board}/b/actions`) draft.waits_for = ['d']
    return route.fulfill({ json: { task: draft, replayed: false } })
  })
  await open(page, tasks)
  const handle = button(page, 'Link from Check figures')
  await handle.hover()
  const point = await card(page, 'Draft').evaluate((node) => {
    const box = node.getBoundingClientRect()
    return { x: box.left + box.width / 2, y: box.top + box.height / 2 }
  })
  const underPointer = () =>
    page.evaluate(
      ({ x, y }) => document.elementFromPoint(x, y)?.closest('article')?.ariaLabel,
      point,
    )
  // Only the preview arrow paints inside a card, at the pointer tip.
  const preview = () =>
    page.locator('main canvas').evaluate((layer: HTMLCanvasElement, { x, y }) => {
      const bounds = layer.getBoundingClientRect()
      const ratio = layer.width / bounds.width
      const pixels = layer
        .getContext('2d')!
        .getImageData((x - bounds.left) * ratio - 6, (y - bounds.top) * ratio - 6, 12, 12)
      return pixels.data.some(Boolean)
    }, point)

  await page.mouse.down()
  await page.mouse.move(point.x, point.y)
  expect(await underPointer()).toBe('Draft')
  await expect.poll(preview).toBe(true)
  draft.waits_for = []
  await expect.poll(underPointer).toBe('Publish')
  const stillDrawing = await preview()
  await page.mouse.up()
  await page.waitForResponse(`**${board}`)
  expect(actions).toEqual([])
  expect(stillDrawing).toBe(false)

  // An unchanged poll must not interrupt the next deliberate drag.
  await handle.hover()
  await page.mouse.down()
  await card(page, 'Draft').hover()
  await (await page.waitForResponse(`**${board}`)).finished()
  await page.mouse.up()
  await expect(button(page, 'Remove Check figures → Draft')).toBeVisible()
  expect(actions).toEqual([[`${board}/b/actions`, { action: 'link', waits_for: ['d'] }]])
})

test('a geometry shift without reordering cannot retarget a stationary drag', async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 1050 })
  const tasks = [task('a', 'Research'), task('b', 'Draft'), task('d', 'Check figures')]
  const actions: unknown[] = []
  await page.route(`**${board}/*/actions`, (route) => {
    const request = route.request()
    actions.push([new URL(request.url()).pathname, request.postDataJSON()])
    return route.fulfill({ json: { task: tasks[0], replayed: false } })
  })
  await open(page, tasks)
  await button(page, 'Link from Check figures').hover()
  const point = await card(page, 'Draft').evaluate((node) => {
    const box = node.getBoundingClientRect()
    return { x: Math.round(box.left + box.width / 2), y: Math.round(box.top) + 8 }
  })
  const layout = () =>
    page
      .getByRole('article')
      .evaluateAll((nodes) =>
        nodes.map((node) => [node.getAttribute('data-step'), node.getAttribute('data-card')]),
      )
  const underPointer = () =>
    page.evaluate(
      ({ x, y }) => document.elementFromPoint(x, y)?.closest('article')?.ariaLabel,
      point,
    )
  const before = await layout()
  await page.mouse.down()
  await page.mouse.move(point.x, point.y)
  expect(await underPointer()).toBe('Draft')

  // A taller header shifts the cards without changing any step or row.
  await page.getByRole('heading', { name: /^Step 1/ }).evaluate((heading) => {
    heading.style.minHeight = '96px'
  })
  expect(await layout()).toEqual(before)
  expect(await underPointer()).toBe('Research')
  await page.mouse.move(point.x, point.y)
  await page.mouse.up()
  await page.waitForResponse(`**${board}`)
  expect(actions).toEqual([])
})

test('keyboard Trace keeps the focused button visible at the bottom of the graph', async ({
  page,
}) => {
  await open(
    page,
    Array.from({ length: 6 }, (_, i) => task(String(i), `Task ${i + 1}`)),
  )
  await page.getByRole('region', { name: 'Task dependencies' }).press('End')
  const trace = button(page, 'Trace Task 6')
  await expect(trace).toBeInViewport({ ratio: 1 })
  await trace.press('Enter')
  await expect(page.getByRole('region', { name: 'Connections for Task 6' })).toBeVisible()
  await expect(trace).toBeFocused()
  await expect(trace).toBeInViewport({ ratio: 1 })
})

test('trace both directions across steps, open the shared panel and read links on a phone', async ({
  page,
}) => {
  const tasks = report()
  tasks.push(task('e', 'Archive', ['c']))
  await page.route(`**${board}/b/files`, (route) => route.fulfill({ json: { files: [] } }))
  await page.route(`**${board}/b`, (route) =>
    route.fulfill({
      json: {
        task: { ...tasks[1], body: 'Prepare a report' },
        comments: [],
        can_edit: false,
        attempts: [],
        run: null,
        plan: { mode: 'classic' },
        cycles: [],
        cost_micro: 0,
      },
    }),
  )
  await open(page, tasks)
  await expect(card(page, 'Research')).toContainText('writer-2')
  await expect(card(page, 'Draft')).toContainText('No model')
  await expect(card(page, 'Research')).toContainText('Blocks 2')
  // Both arrows (including the one skipping Draft) must be distinguishable at Publish.
  await expect
    .poll(() =>
      card(page, 'Publish').evaluate((node) => {
        const layer = document.querySelector('main canvas')!
        if (!(layer instanceof HTMLCanvasElement)) return 0
        const box = node.getBoundingClientRect()
        const bounds = layer.getBoundingClientRect()
        const ratio = layer.width / bounds.width
        const pixels = layer
          .getContext('2d')!
          .getImageData(
            (box.left - bounds.left - 5) * ratio,
            (box.top - bounds.top) * ratio,
            1,
            box.height * ratio,
          ).data
        let arrows = 0
        for (let i = 3; i < pixels.length; i += 4) {
          if (pixels[i] && !pixels[i - 4]) arrows++
        }
        return arrows
      }),
    )
    .toBe(2)
  await shot(page, 'graph')
  await button(page, 'Trace Draft').press('Enter')
  await expect(card(page, 'Research')).toContainText('Upstream')
  await expect(card(page, 'Archive')).toContainText('Downstream')
  await expect(card(page, 'Check figures')).not.toContainText('Upstream')
  await shot(page, 'trace')
  await button(page, 'Open Draft').press('Enter')
  await expect(page.getByRole('dialog')).toContainText('Prepare a report')
  await page.keyboard.press('Escape')
  await page.getByLabel('Project completion card').selectOption('c')
  await expect(page.getByRole('article')).toHaveCount(3)
  await page.setViewportSize({ width: 360, height: 740 })
  await button(page, 'Trace Publish').press('Enter')
  const links = page.getByRole('region', { name: 'Connections for Publish' })
  await expect(links).toContainText('Waits for')
  await expect(links.getByRole('button', { name: 'Remove Research → Publish' })).toBeInViewport()
  await expect(links.getByRole('button', { name: 'Remove Draft → Publish' })).toBeInViewport()
  await shot(page, 'phone')
})

test('measure switching to 300 cards through paint and jump to the last one', async ({ page }) => {
  const tasks = Array.from({ length: 300 }, (_, i) =>
    task(String(i), `Task ${i + 1}`, i < 10 ? [] : [String(i - 10)]),
  )
  await open(page, tasks, false)
  await expect(page.getByRole('link', { name: 'Task 300', exact: true })).toBeVisible()
  const elapsed = await button(page, 'Graph').evaluate(async (el) => {
    const start = performance.now()
    if (!(el instanceof HTMLButtonElement)) throw new Error('Expected the Graph button')
    el.click()
    while (document.querySelectorAll('main article').length !== 300)
      await new Promise(requestAnimationFrame)
    await new Promise(requestAnimationFrame)
    return performance.now() - start
  })
  console.log(`Graph: 300 cards, ${Math.round(elapsed)} ms from switching to paint`)
  const search = page.getByRole('searchbox', { name: 'Find a card' })
  await search.fill('Task 300')
  await search.press('Enter')
  const trace = button(page, 'Trace Task 300')
  await expect(trace).toBeFocused()
  await expect(trace).toBeInViewport({ ratio: 1 })
  await expect(card(page, 'Task 300')).toBeInViewport()
  await expect(card(page, 'Task 1')).not.toBeInViewport()
  await shot(page, 'large')
})
