import { expect } from '../fixtures'
import { companyOptions, signInAs, test } from '../companyFixtures'
import { operator } from '../companyStand'

test.use(companyOptions)

test('two different members see creation and reordering on idle boards', async ({
  page,
  browser,
  playwright,
  baseURL,
}) => {
  test.slow()
  const team = `desk-${Date.now().toString(36)}`
  const other = await (await browser.newContext()).newPage()
  const first = await signInAs(page, 'Max')
  const second = await signInAs(other, 'Lea')
  expect(first).not.toBe(second)
  const admin = await playwright.request.newContext({
    baseURL,
    ignoreHTTPSErrors: true,
    extraHTTPHeaders: { authorization: `Bearer ${operator.token}` },
  })
  await expect(await admin.post('/api/v1/teams', { data: { team } })).toBeOK()
  for (const id of [first, second]) {
    await expect(
      await admin.put(`/api/v1/teams/${team}/members/${id}`, { data: { role: 'member', seen: 0 } }),
    ).toBeOK()
  }
  await admin.dispose()
  for (const member of [page, other]) {
    await member.goto(`/app/teams/${team}/board`)
    await expect(member.getByRole('heading', { name: 'To do' })).toBeVisible()
  }
  for (const title of ['Prepare', 'Publish']) {
    await page
      .getByRole('region', { name: 'To do' })
      .getByRole('button', { name: 'Add to To do' })
      .click()
    await page.getByRole('textbox', { name: 'Title' }).fill(title)
    await page.getByRole('button', { name: 'Add task', exact: true }).click()
    await expect(other.getByRole('link', { name: title })).toBeVisible()
  }
  await other.getByRole('button', { name: 'Move Prepare' }).click()
  await other.getByRole('menuitem', { name: 'Move down' }).click()
  await expect(page.getByRole('region', { name: 'To do' }).getByRole('link')).toHaveText([
    'Publish',
    'Prepare',
  ])

  await page.getByRole('link', { name: 'Publish' }).click()
  const panel = page.getByRole('dialog')
  await expect(panel.getByText('nobody', { exact: true })).toBeVisible()
  await other.getByRole('link', { name: 'Publish' }).click()
  const editor = other.getByRole('dialog')
  await editor.getByRole('radio', { name: 'Me', exact: true }).click()
  await editor.getByRole('button', { name: 'Assign', exact: true }).click()
  await expect(panel.getByText(/Assignee:/).getByText('Lea', { exact: true })).toBeVisible()
  await editor.getByRole('button', { name: 'Cancel task' }).click()
  await expect(panel.getByText('cancelled', { exact: true })).toBeVisible()
  await expect(panel.getByRole('button', { name: 'Assign', exact: true })).toBeHidden()
  await other.context().close()
})
