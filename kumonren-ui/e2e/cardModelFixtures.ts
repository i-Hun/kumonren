import type { Page } from '@playwright/test'

export const models = ['Atlas', 'Swift']
export const card = {
  id: 't1',
  title: 'Check the totals',
  body: 'Compare the two reports.',
  status: 'ready',
  assignee: 'agent',
  assignment: 1,
  revision: 0,
  waits_for: [],
  block: null,
  comment_count: 0,
  review_required: true,
  priority: 'normal',
  model: null,
  model_source: null,
}

/** A personal card as the hub reads it, with one attempt of the agent. */
export function personalDetail(
  task: object,
  attempt: { revision: number; model: string; cost_micro: number | null },
) {
  const unwritten = { who: 'agent', result: null, note: null, note_code: null, answer: null }
  return {
    task,
    attempts: [{ ...attempt, ...unwritten }],
    comments: [],
    can_edit: false,
    plan: { mode: 'classic', start_at: null, start_note: null },
    cycles: [],
    run: null,
    stop_reason: null,
  }
}

export async function shot(page: Page, name: string) {
  if (process.env.SHOTS_DIR)
    await page.screenshot({ path: `${process.env.SHOTS_DIR}/${name}.png`, animations: 'disabled' })
}

export async function select(page: Page, name: string, choice: string) {
  await page.getByRole('combobox', { name, exact: true }).click()
  await page.getByRole('option', { name: choice, exact: true }).click()
}
