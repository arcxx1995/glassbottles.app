import { expect, test, type Browser } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn } from './helpers'

// Wave 2, meet people (migration 075): the Deck, the Noticeboard, Open House,
// Strangers at Sea and their settings. The async screen doesn't run here; the
// test stamps verdicts and pairs pen pals with the service role.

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
const crew = (a: string, b: string) => {
  const [x, y] = [a, b].sort()
  return admin.from('crew').insert({ a: x, b: y })
}
const ago = (min: number) => new Date(Date.now() - min * 60_000).toISOString()

test('the Deck shows crew on deck, and a wave reaches them', async ({ browser }) => {
  const a = await member(browser, 'deck-a')
  const b = await member(browser, 'deck-b')
  await crew(a.id, b.id)
  await admin.from('member_profiles').update({ last_seen: new Date().toISOString() }).eq('user_id', b.id)
  await b.page.goto('/gatherings')
  await a.page.goto('/gatherings')
  const row = a.page.locator(`[data-deck="${b.alias}"]`)
  await expect(row).toBeVisible()
  await row.getByRole('button', { name: 'Wave' }).click()
  await expect(row.getByText('You waved.')).toBeVisible()
  await expect(b.page.getByText(`${a.alias} waved from the deck`)).toBeVisible()

  // Below deck: hidden from crew.
  await b.page.goto('/settings')
  await b.page.getByRole('switch', { name: 'Show me on deck' }).click()
  await expect(b.page.getByRole('switch', { name: 'Show me on deck' })).toHaveAttribute('aria-checked', 'false')
  await a.page.reload()
  await expect(a.page.getByText('No one from your crew is on deck right now.')).toBeVisible()
  await a.ctx.close()
  await b.ctx.close()
})

test('Noticeboard: a seat later today for crew, a table now for anyone', async ({ browser }) => {
  const a = await member(browser, 'notice-a')
  const b = await member(browser, 'notice-b')
  const c = await member(browser, 'notice-c')
  await crew(a.id, b.id)
  await admin.from('notices').update({ closed_at: new Date().toISOString() }).is('closed_at', null)

  // Later today: a Quiet Shift at the first slot.
  await a.page.goto('/gatherings')
  await a.page.getByRole('button', { name: 'Put up a notice' }).click()
  await a.page.getByRole('tab', { name: 'Later today' }).click()
  await a.page.getByRole('button', { name: 'Put it up' }).click()
  await expect(a.page.getByText('Your notice')).toBeVisible()

  // Crew see it at once; a stranger doesn't, yet.
  await b.page.goto('/gatherings')
  const forB = b.page.locator('[data-notice]').filter({ hasText: a.alias })
  await forB.getByRole('button', { name: 'Save a seat' }).click()
  await expect(forB.getByText('Seat kept')).toBeVisible()
  await c.page.goto('/gatherings')
  await expect(c.page.locator('[data-notice]')).toHaveCount(0)
  await a.page.locator('[data-notice]').getByRole('button', { name: 'Take down' }).click()
  await expect(a.page.getByText('Your notice')).toHaveCount(0)

  // Now: A sits at a Deep Water table and invites others in.
  await a.page.getByRole('button', { name: 'Find a partner' }).click()
  await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = a.page.url().split('/').pop()
  await a.page.goto('/gatherings')
  await a.page.getByRole('button', { name: 'Put up a notice' }).click()
  await expect(a.page.getByText('Invite others into your Deep Water.')).toBeVisible()
  await a.page.getByRole('button', { name: 'Put it up' }).click()
  await expect(a.page.getByText('Your notice')).toBeVisible()
  await admin.from('notices').update({ created_at: ago(5) }).eq('poster_id', a.id)
  await c.page.reload()
  await c.page.locator('[data-notice]').filter({ hasText: a.alias }).getByRole('button', { name: 'Join' }).click()
  await c.page.waitForURL(new RegExp(`/gatherings/${room}$`))
  for (const m of [a, b, c]) await m.ctx.close()
})

test('Open House: wander in, leave a pebble; the owner never learns who', async ({ browser }) => {
  const a = await member(browser, 'open-a')
  const c = await member(browser, 'open-c')
  await admin.from('member_profiles').update({ open_house: false }).neq('user_id', a.id)

  await c.page.goto('/cabin/wander')
  await expect(c.page.getByText('No Cabins are open to visitors right now.', { exact: false })).toBeVisible()

  await a.page.goto('/settings')
  await a.page.getByRole('switch', { name: 'Open House' }).click()
  await expect(a.page.getByRole('switch', { name: 'Open House' })).toHaveAttribute('aria-checked', 'true')

  await c.page.reload()
  await expect(c.page.getByRole('heading', { name: a.alias })).toBeVisible()
  await c.page.getByRole('button', { name: 'Leave a star' }).click()
  await expect(c.page.getByText('You left a pebble here today.')).toBeVisible()

  await a.page.goto('/cabin')
  await expect(a.page.getByRole('heading', { name: 'Pebbles by the door' })).toBeVisible()
  await expect(a.page.getByText(c.alias)).toHaveCount(0)
  await a.ctx.close()
  await c.ctx.close()
})

test('Strangers at Sea: opt in, write, keep in touch both ways → crew', async ({ browser }) => {
  const a = await member(browser, 'pen-a')
  const c = await member(browser, 'pen-c')

  await a.page.goto('/settings')
  await a.page.getByRole('button', { name: 'Books' }).click()
  await expect(a.page.getByRole('button', { name: 'Books' })).toHaveAttribute('aria-pressed', 'true')
  await a.page.getByLabel('Daily digest').selectOption('20')
  await a.page.reload()
  await expect(a.page.getByLabel('Daily digest')).toHaveValue('20')

  await a.page.goto('/letters/strangers')
  await a.page.getByRole('switch', { name: 'Pair me with a pen pal next Monday' }).click()
  await expect(a.page.getByRole('switch', { name: 'Pair me with a pen pal next Monday' })).toHaveAttribute('aria-checked', 'true')

  // Monday's matcher, stood in for by the service role.
  const [x, y] = [a.id, c.id].sort()
  await admin.from('penpal_pairs').insert({ a: x, b: y, week: new Date().toISOString().slice(0, 10), prompt: 'What helps you on a heavy day?' })
  await a.page.reload()
  await expect(a.page.getByText('What helps you on a heavy day?')).toBeVisible()
  await a.page.getByLabel(`Your letter to ${c.alias}`).fill('Tea, and a window to look out of.')
  await a.page.getByRole('button', { name: 'Seal & send' }).click()
  await expect(a.page.getByText('Being read by the screen')).toBeVisible()
  await admin.from('letters').update({ screen: 'ok', deliver_at: ago(1) }).eq('from_id', a.id)

  await c.page.goto('/letters')
  await expect(c.page.getByText(`Writing with ${a.alias}`)).toBeVisible()
  await c.page.getByRole('link', { name: /Strangers at Sea/ }).click()
  await expect(c.page.getByText('Tea, and a window to look out of.')).toBeVisible()
  await c.page.getByRole('button', { name: 'Keep in touch' }).click()
  await expect(c.page.getByText(/You’d like to keep in touch/)).toBeVisible()

  await a.page.getByRole('button', { name: 'Keep in touch' }).click()
  await expect(a.page.getByText('Crew now.')).toBeVisible()
  await a.ctx.close()
  await c.ctx.close()
})
