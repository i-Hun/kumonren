// The main path on a phone: nothing scrolls sideways, and the keyboard alone does the rest.
import { randomBytes } from 'node:crypto'
import type { Page } from '@playwright/test'
import { readable } from './axe'
import { askMe, expect, joinNewTeam, test } from './fixtures'
import { skillPackage } from './skillPackage'

test.use({ viewport: { width: 360, height: 740 }, hasTouch: true, isMobile: true })

/** A word with no place to break, as an address or the name of a file is. */
const long = `https://example.test/${'quarterly-report-'.repeat(6)}`
const own = () => randomBytes(4).toString('hex')

/**
 * Neither the page nor a part of it scrolls or cuts off sideways, and every
 * control is on the screen. Text that ends in an ellipsis is meant to be cut.
 */
async function fits(page: Page, where: string) {
  await page.evaluate(async () => {
    const finite = document
      .getAnimations()
      .filter((animation) => animation.effect?.getComputedTiming().endTime !== Infinity)
    await Promise.allSettled(finite.map((animation) => animation.finished))
  })
  const wide = await page.evaluate(() => {
    const found: string[] = []
    const name = (element: Element) => element.outerHTML.slice(0, 160)
    const page = document.scrollingElement!.scrollWidth
    if (page > 360) found.push(`the page is ${page} px wide`)
    for (const element of document.querySelectorAll('body *')) {
      // A field scrolls its own text.
      if (!element.checkVisibility() || element.matches('input')) continue
      const { overflowX, textOverflow } = getComputedStyle(element)
      // Out of sight, for screen readers only.
      if (element.clientWidth <= 1) continue
      if (overflowX !== 'visible' && textOverflow !== 'ellipsis') {
        const { scrollWidth, clientWidth } = element
        if (scrollWidth > clientWidth + 1) {
          found.push(`${scrollWidth} px in ${clientWidth} px: ${name(element)}`)
        }
      }
      if (element.matches('a, button, textarea, summary, [role="combobox"]')) {
        const { left, right } = element.getBoundingClientRect()
        if (left < -1 || right > 361) found.push(`from ${left} to ${right}: ${name(element)}`)
      }
    }
    return found
  })
  expect(wide, `${where}\n${wide.join('\n')}`).toEqual([])
}

async function enter(page: Page) {
  await page.goto('/app/')
  await page.getByLabel('Local access token').fill(process.env.E2E_TOKEN!)
  await page.getByRole('button', { name: 'Sign in' }).click()
  await expect(page.getByRole('heading', { name: 'What should the agent do?' })).toBeVisible()
}

/** Writes and sends with the keys alone. */
async function say(page: Page, text: string) {
  const message = page.getByRole('textbox', { name: 'Message' })
  await message.focus()
  await page.keyboard.type(text)
  await page.keyboard.press('Enter')
  await expect(message).toHaveValue('')
}

async function press(page: Page, key: string, name: string) {
  await page.keyboard.press(key)
  await expect(page.locator(':focus')).toHaveAccessibleName(name)
}

test('a person reads answers and approves an action from a phone', async ({ page }) => {
  test.slow()
  await enter(page)
  await fits(page, 'start page')
  await readable(page, 'start page')

  const first = `Read ${own()} ${long}`
  await say(page, first)
  await expect(page.getByText(`You wrote: ${first}`)).toBeVisible()
  await expect(page.getByRole('status')).toHaveText('Ready')
  await page.getByText(/^1 step, /).click()
  await fits(page, 'answer with its steps')
  await readable(page, 'answer with its steps')

  await say(page, 'Send a long letter')
  const approval = page.getByRole('region', { name: 'Allow send?' })
  await expect(approval).toBeVisible()
  await approval.getByText('Exact text of the call').click()
  await fits(page, 'request for approval')
  await readable(page, 'request for approval')

  // From the field of the message back to the buttons of the request.
  await page.getByRole('textbox', { name: 'Message' }).focus()
  await press(page, 'Shift+Tab', 'Approve')
  await press(page, 'Shift+Tab', 'Deny')
  await press(page, 'Tab', 'Approve')
  await page.keyboard.press('Enter')
  await expect(approval).toBeHidden()
  // The focus stays in the conversation and does not fall back to its start.
  await expect(page.locator('main [role="region"][tabindex="0"]')).toBeFocused()
  await expect(page.getByText('The tool said: ')).toBeVisible()
  await expect(page.getByRole('status')).toHaveText('Ready')
  await fits(page, 'after the approval')
})

test('a person answers a question and finds a conversation from a phone', async ({ page }) => {
  test.slow()
  await enter(page)
  await askMe(page)
  // The hub cuts a long title: the first words find the conversation again.
  const words = `Ask me first ${own()}`
  await say(page, `${words} ${long}`)
  const question = page.getByRole('region', { name: 'Which month?' })
  await expect(question).toBeVisible()
  await fits(page, 'question')
  await readable(page, 'question')

  // The button of an empty answer takes no focus.
  await page.getByRole('textbox', { name: 'Message' }).focus()
  await press(page, 'Shift+Tab', 'Your own answer')
  await page.keyboard.type('Early January')
  await press(page, 'Tab', 'Answer')
  await page.keyboard.press('Enter')
  await expect(page.getByText('The tool said: The person answered: Early January')).toBeVisible()
  await expect(question).toBeHidden()
  await expect(page.getByRole('status')).toHaveText('Ready')

  await page.getByRole('button', { name: 'Menu' }).focus()
  await page.keyboard.press('Enter')
  const list = page.getByRole('navigation', { name: 'Conversations' })
  await expect(list.getByRole('link', { name: words })).toBeVisible()
  await fits(page, 'menu with the conversations')
  await readable(page, 'menu with the conversations')

  await list.getByRole('button', { name: `Actions for ${words}` }).focus()
  await page.keyboard.press('Enter')
  await page.getByRole('menuitem', { name: 'Rename' }).press('Enter')
  await expect(page.getByRole('dialog').getByRole('textbox', { name: 'Title' })).toBeFocused()
  await fits(page, 'dialog of a new title')
  await page.keyboard.press('Escape')
  await expect(page.getByRole('dialog', { name: 'Rename the conversation' })).toBeHidden()
  await list.getByRole('link', { name: words }).press('Enter')
  await expect(list).toBeHidden()
  await expect(page.getByRole('heading', { level: 1 })).toContainText(words)
  await page.waitForLoadState('networkidle')
})

test('the board and a task fit a phone', async ({ page }) => {
  test.slow()
  await enter(page)
  const team = `phone-${own()}`
  await joinNewTeam(page, team)
  await page.goto(`/app/teams/${team}/board`)
  await expect(page.getByRole('heading', { name: 'Done', exact: true })).toBeAttached()
  await page.getByRole('button', { name: 'Table', exact: true }).click()
  const title = page.getByRole('textbox', { name: 'Title' })
  await title.fill(long)
  await page.getByRole('textbox', { name: 'Body' }).fill(long)
  await page.getByRole('radio', { name: 'The agent' }).click()
  await page.getByRole('radio', { name: 'Automatic check' }).click()
  await expect(page.getByRole('textbox', { name: 'Criterion' })).toBeVisible()
  await fits(page, 'form of a task with a goal')
  await page.getByRole('radio', { name: 'Me', exact: true }).click()
  await page.getByRole('button', { name: 'Add task' }).click()
  await expect(page.getByRole('link', { name: long })).toBeVisible()
  await title.fill('Print the catalogue')
  await page.getByRole('checkbox', { name: long, exact: true }).click()
  await page.getByRole('button', { name: 'Add task' }).click()
  await expect(page.getByText(`Waits for: ${long}`)).toBeVisible()
  await page.waitForLoadState('networkidle')
  await fits(page, 'board')
  await readable(page, 'board')

  await page.getByRole('link', { name: 'Print the catalogue' }).click()
  await expect(page.getByRole('button', { name: `Stop waiting for ${long}` })).toBeVisible()
  await fits(page, 'task that waits')
  await readable(page, 'task that waits')

  await page.getByRole('link', { name: `Board of ${team}` }).click()
  await page.getByRole('button', { name: 'Table', exact: true }).click()
  await page.getByRole('link', { name: long }).click()
  await page.getByRole('button', { name: 'Start' }).click()
  await page.getByRole('textbox', { name: 'Result' }).fill(long)
  await page.getByRole('button', { name: 'Finish' }).click()
  await expect(page.getByText('done', { exact: true })).toBeVisible()
  await page.waitForLoadState('networkidle')
  await fits(page, 'finished task')
})

test('spend and limits fit a phone', async ({ page }) => {
  await enter(page)
  const question = `Spend ${own()} ${long}`
  await say(page, question)
  await expect(page.getByText(`You wrote: ${question}`)).toBeVisible()
  await page.goto('/app/spend')
  await expect(page.getByRole('table')).toBeVisible()
  await page.getByRole('button', { name: /^Change limit of Local user/ }).click()
  await expect(page.getByRole('button', { name: 'Save limit' })).toBeVisible()
  await page.waitForLoadState('networkidle')
  await fits(page, 'spend')
  await readable(page, 'spend')
})

test('an import of skills fits a phone', async ({ page }) => {
  await enter(page)
  await page.goto('/app/skill-import')
  await page.getByRole('textbox', { name: 'Address of the repository' }).fill(long)
  await fits(page, 'form of an import')
  await page.getByRole('radio', { name: 'An archive from this computer' }).click()
  // The name of a skill has up to 64 characters.
  const name = `phone-${own()}-${'quarterly-report-'.repeat(2)}x`
  await page.getByLabel('Archive', { exact: true }).setInputFiles(skillPackage(name))
  await page.getByRole('button', { name: 'Import', exact: true }).click()
  await expect(page.getByRole('link', { name })).toBeVisible()
  await page.waitForLoadState('networkidle')
  await fits(page, 'what an import brought')
  await readable(page, 'what an import brought')
})
