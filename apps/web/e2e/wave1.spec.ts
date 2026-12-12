import { expect, test, type Browser, type Page } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn } from './helpers'

// Wave 1 (migration 073): Sensory Kit (free), Ship's Barometer, Task
// Untangler, Anchor Routines, Tidy Tide. The untangle edge function doesn't run
// here: its answers are stubbed or its rows written with the service role.

const KEEPER = process.env.NEXT_PUBLIC_KEEPER === 'on'

async function member(browser: Browser, name: string) {
  const u = await makeUser(name)
  await makeKeeper(u.id)
  const ctx = await browser.newContext({ reducedMotion: 'reduce' })
  const page = await ctx.newPage()
  await signIn(page, u.email)
  await page.goto('/cabin')
  await page.getByRole('heading', { level: 2 }).first().waitFor()
  const { data } = await admin.from('member_profiles').select('public_id, alias').eq('user_id', u.id).single()
  return { ...u, page, ctx, pid: data!.public_id as string, alias: data!.alias as string }
}

const html = (page: Page) => page.locator('html')

test('the Sensory Kit is free and sticks on this device', async ({ page }) => {
  const u = await makeUser('sensory')
  await signIn(page, u.email)
  await page.goto('/settings')
  await page.getByRole('radio', { name: /Lexend/ }).click()
  await expect(html(page)).toHaveAttribute('data-read-font', 'lexend')
  await page.getByLabel('Text size').fill('1.2')
  await expect(html(page)).toHaveAttribute('style', /--text-scale: 1\.2/)
  await page.getByRole('switch', { name: 'Low stimulus' }).click()
  await expect(html(page)).toHaveAttribute('data-lowstim', '')
  await page.reload()
  await expect(html(page)).toHaveAttribute('data-read-font', 'lexend')
  await expect(html(page)).toHaveAttribute('data-lowstim', '')

  // Sea sounds keep playing as you move around the app, and stop from the pill.
  await page.getByRole('button', { name: 'Play' }).click()
  await page.getByRole('link', { name: 'Sea' }).click()
  const pill = page.getByRole('button', { name: 'Sea sounds on' })
  await expect(pill).toBeVisible()
  await pill.click()
  await expect(pill).toHaveCount(0)
})

test.describe('members', () => {
  test.skip(!KEEPER, 'Keeper is off in this build')

  test('Barometer: private unless shared, then crew see it', async ({ browser }) => {
    const a = await member(browser, 'baro-a')
    const b = await member(browser, 'baro-b')
    const [x, y] = [a.id, b.id].sort()
    await admin.from('crew').insert({ a: x, b: y })

    await a.page.getByRole('radio', { name: 'Stormy' }).click()
    await expect(a.page.getByRole('radio', { name: 'Stormy' })).toHaveAttribute('aria-checked', 'true')
    await b.page.reload()
    await expect(b.page.getByTitle('Mind weather: Stormy')).toHaveCount(0)
    await a.page.getByRole('switch', { name: 'Share mind weather with crew today' }).click()
    await expect(a.page.getByRole('switch', { name: 'Share mind weather with crew today' })).toHaveAttribute('aria-checked', 'true')
    await b.page.reload()
    await expect(b.page.getByTitle('Mind weather: Stormy')).toBeVisible()
    await a.ctx.close()
    await b.ctx.close()
  })

  test('Untangler: tick steps, take one to a Quiet Shift, crisis gets help', async ({ browser }) => {
    const a = await member(browser, 'untangle')
    await admin.from('untangles').insert({
      user_id: a.id, task: 'Sort the tax letter',
      steps: [{ text: 'Find the envelope', done: false }, { text: 'Open it', done: false }],
    })
    await a.page.goto('/untangle')
    await a.page.getByRole('checkbox', { name: 'Find the envelope' }).check()
    await expect(a.page.getByRole('checkbox', { name: 'Find the envelope' })).toBeChecked()
    await a.page.getByRole('button', { name: 'Take the next step to a Quiet Shift' }).click()
    await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
    await expect(a.page.getByLabel(/Your goal/)).toHaveValue('Open it')

    // The edge function's crisis answer, stubbed.
    await a.page.goto('/untangle')
    const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type' }
    await a.page.route('**/functions/v1/untangle', (r) =>
      r.request().method() === 'OPTIONS' ? r.fulfill({ status: 200, headers: cors }) : r.fulfill({ status: 200, headers: cors, json: { crisis: true } }))
    await a.page.getByLabel('What feels too big right now?').fill('I can not go on')
    await a.page.getByRole('button', { name: 'Untangle' }).click()
    await expect(a.page.getByText('This sounds heavier than a task.')).toBeVisible()
    await a.ctx.close()
  })

  test('Routines: make one, tick it, go step by step', async ({ browser }) => {
    const a = await member(browser, 'routine')
    await a.page.goto('/routines')
    await a.page.getByRole('button', { name: 'Make your first routine' }).click()
    const sheet = a.page.getByRole('dialog')
    await sheet.getByLabel('Name').fill('Morning')
    await sheet.getByLabel('Step 1', { exact: true }).fill('Glass of water')
    await sheet.getByRole('button', { name: 'Add a step' }).click()
    await sheet.getByLabel('Step 2', { exact: true }).fill('Stretch')
    await sheet.getByLabel('Minutes for step 2').fill('5')
    await sheet.getByLabel(/Remind me at/).fill('07:30')
    await sheet.getByRole('button', { name: 'Save' }).click()
    await expect(sheet).toHaveCount(0)
    await expect(a.page.getByText('07:30')).toBeVisible()

    await a.page.getByRole('checkbox', { name: 'Glass of water' }).check()
    await expect(a.page.getByText('1 of 2 today')).toBeVisible()
    await a.page.getByRole('button', { name: 'Step by step' }).click()
    await expect(a.page.getByText('Stretch', { exact: true })).toBeVisible()
    await expect(a.page.getByRole('timer')).toBeVisible()
    await a.page.getByRole('button', { name: 'Done, next' }).click()
    await expect(a.page.getByText('All done for today. Well anchored.')).toBeVisible()
    const { data } = await admin.from('routines').select('remind_at, steps').eq('user_id', a.id).single()
    expect(data?.remind_at).toBe('07:30:00')
    expect(data?.steps).toEqual([{ label: 'Glass of water', minutes: 0 }, { label: 'Stretch', minutes: 5 }])
    await a.ctx.close()
  })

  test('Tidy Tide: others see the kind of chore, never the chore', async ({ browser }) => {
    await admin.from('rooms').update({ finished_at: new Date().toISOString() }).eq('kind', 'tidy_tide').is('starts_at', null)
    const a = await member(browser, 'tidy-a')
    const b = await member(browser, 'tidy-b')
    await a.page.goto('/gatherings')
    await a.page.getByRole('button', { name: 'Start or join a Tidy Tide' }).click()
    await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
    const room = a.page.url().split('/').pop()!
    await b.page.goto('/gatherings')
    await b.page.getByRole('button', { name: 'Start or join a Tidy Tide' }).click()
    await b.page.waitForURL(`**/gatherings/${room}`)
    await a.page.getByRole('button', { name: 'Begin' }).click()

    await a.page.getByLabel('A chore').fill('The drawer with the cables')
    await a.page.getByLabel('Kind of chore').selectOption('desk')
    await a.page.getByRole('button', { name: 'Add chore' }).click()
    await a.page.getByRole('button', { name: 'Roll the chore dice' }).click()
    await expect(a.page.getByText('The drawer with the cables').first()).toBeVisible()
    await expect(b.page.getByLabel('Tidying now').getByLabel('Desk')).toBeVisible({ timeout: 10_000 })
    await expect(b.page.getByText('The drawer with the cables')).toHaveCount(0)
    await a.ctx.close()
    await b.ctx.close()
  })
})
