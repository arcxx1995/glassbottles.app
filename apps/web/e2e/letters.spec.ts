import { expect, test, type Browser } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn } from './helpers'

// Letters, battery, Crew wall and Driftwood wall (migration 069). The async
// screen (screen-bottle) doesn't run here, so the test stamps its verdict and
// moves the delivery hour with the service role.

test.skip(process.env.NEXT_PUBLIC_KEEPER !== 'on', 'Keeper is off in this build')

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

test('crew write letters, carve driftwood, and can walk away', async ({ browser }) => {
  const a = await member(browser, 'letter-a')
  const b = await member(browser, 'letter-b')
  const [x, y] = [a.id, b.id].sort()
  await admin.from('crew').insert({ a: x, b: y })

  // A writes to B.
  await a.page.goto(`/letters/${b.pid}`)
  await a.page.getByLabel(`Your letter to ${b.alias}`).fill('The rain on the hull kept me company today.')
  await a.page.getByRole('button', { name: 'Seal & send' }).click()
  await expect(a.page.getByText('Being read by the screen')).toBeVisible()
  await expect(a.page.getByText(/You’ve written to .* today/)).toBeVisible()

  // Nothing for B until it's screened and its hour has passed.
  await b.page.goto(`/letters/${a.pid}`)
  await expect(b.page.getByText('No letters yet. Yours would be the first.')).toBeVisible()
  await admin.from('letters').update({ screen: 'ok', deliver_at: new Date(Date.now() - 60_000).toISOString() })
    .eq('from_id', a.id)

  await b.page.goto('/sea')
  await expect(b.page.getByRole('link', { name: /Cabin/ }).getByLabel('1 unread')).toBeVisible()
  await b.page.goto('/letters')
  await b.page.getByRole('link', { name: new RegExp(a.alias) }).click()
  await expect(b.page.getByText('The rain on the hull kept me company today.')).toBeVisible()
  await b.page.goto('/sea')
  await expect(b.page.getByRole('link', { name: /Cabin/ }).getByLabel(/unread/)).toHaveCount(0)

  // The writer never learns it arrived or was read.
  await a.page.reload()
  await expect(a.page.getByText('On its way')).toBeVisible()
  await expect(a.page.getByText(/\barrived\b|\bread\b|\bseen\b/i)).toHaveCount(0)

  // B carves a line on A's Driftwood wall; A sees it once screened, and hides it.
  await b.page.goto(`/cabin/${a.pid}`)
  await b.page.getByLabel(/A line for .* Driftwood wall/).fill('Thanks for the quiet company.')
  await b.page.getByRole('button', { name: 'Carve' }).click()
  await expect(b.page.getByText('Your line is being read by the screen.')).toBeVisible()
  await admin.from('driftwood_notes').update({ screen: 'ok' }).eq('author_id', b.id)
  await a.page.goto('/cabin')
  await expect(a.page.getByText('Thanks for the quiet company.')).toBeVisible()
  await a.page.getByRole('button', { name: `Hide ${b.alias}’s note` }).click()
  await expect(a.page.getByText('Thanks for the quiet company.')).toHaveCount(0)

  // A hangs B on the Crew wall and sets the battery to Low; B sees Low.
  await a.page.getByRole('button', { name: 'Choose your Crew wall' }).click()
  await a.page.getByRole('dialog').getByRole('button', { name: new RegExp(b.alias) }).click()
  await a.page.getByRole('button', { name: 'Hang them up' }).click()
  await expect(a.page.getByRole('dialog')).toHaveCount(0)
  const { data: wall } = await admin.from('crew_wall').select('member_id').eq('owner_id', a.id)
  expect(wall).toEqual([{ member_id: b.id }])
  await a.page.getByRole('radio', { name: /Low/ }).click()
  await expect(a.page.getByRole('radio', { name: /Low/ })).toHaveAttribute('aria-checked', 'true')
  await b.page.goto('/cabin')
  await expect(b.page.getByTitle('Social battery: Low')).toBeVisible()

  // B reports A's letter: hidden, and they're no longer crew. A isn't told.
  await b.page.goto(`/letters/${a.pid}`)
  await b.page.getByRole('button', { name: 'Report this letter' }).click()
  await b.page.getByRole('button', { name: 'Other' }).click()
  await expect(b.page.getByText(/Reported\. It’s hidden/)).toBeVisible()
  await a.page.goto('/cabin')
  await expect(a.page.getByText(b.alias)).toHaveCount(0)
  const { data: report } = await admin.from('user_reports').select('kind, evidence').eq('subject_id', a.id)
  expect(report).toEqual([{ kind: 'letter', evidence: 'The rain on the hull kept me company today.' }])

  await a.ctx.close()
  await b.ctx.close()
})

test('a stranger cannot open a Cabin', async ({ browser }) => {
  const a = await member(browser, 'stranger-a')
  const b = await member(browser, 'stranger-b')
  await b.page.goto(`/cabin/${a.pid}`)
  await expect(b.page.getByText('Cabins open to crew only.')).toBeVisible()
  await a.ctx.close()
  await b.ctx.close()
})
