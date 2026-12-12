import { expect, test, type Browser } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn } from './helpers'

// Deep Water (migration 070): matched into one table, turn-based cards,
// answers shown only once screened. The async screen doesn't run here, so the
// test hands down its verdict through apply_text_screen (service role).

test.skip(process.env.NEXT_PUBLIC_KEEPER !== 'on', 'Keeper is off in this build')

async function member(browser: Browser, name: string) {
  const u = await makeUser(name)
  await makeKeeper(u.id)
  const ctx = await browser.newContext({ reducedMotion: 'reduce' })
  const page = await ctx.newPage()
  await signIn(page, u.email)
  return { ...u, page, ctx }
}

test('two members talk through a few cards', async ({ browser }) => {
  // A table nobody else is waiting at: clear old ones from earlier runs.
  await admin.from('rooms').update({ finished_at: new Date().toISOString() }).eq('kind', 'deep_water').is('starts_at', null)
  const a = await member(browser, 'deep-a')
  const b = await member(browser, 'deep-b')

  await a.page.goto('/gatherings')
  await a.page.getByRole('button', { name: 'Find a partner' }).click()
  await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = a.page.url().split('/').pop()!
  await expect(a.page.getByText('Waiting for someone to sit across from you…')).toBeVisible()

  await b.page.goto('/gatherings')
  await expect(b.page.getByText('Someone is waiting for a partner.')).toBeVisible()
  await b.page.getByRole('button', { name: 'Find a partner' }).click()
  await b.page.waitForURL(`**/gatherings/${room}`)

  // The full table begins; A (first seated) draws, seen by B through Realtime.
  await expect(a.page.getByText('Your turn: how deep?')).toBeVisible({ timeout: 10_000 })
  await expect(b.page.getByText(/is choosing a card/)).toBeVisible()
  await a.page.getByRole('button', { name: /^Shallows/ }).click()
  const cards = (p: typeof a.page) => p.getByRole('list', { name: 'Cards' }).getByRole('listitem').filter({ hasText: 'you drew' }).or(
    p.getByRole('list', { name: 'Cards' }).getByRole('listitem').filter({ hasText: 'they drew' }))
  await expect(cards(b.page)).toHaveCount(1, { timeout: 10_000 })

  // A answers; B sees nothing until the screen says ok.
  await a.page.getByLabel('Your answer').fill('Rain on a tin roof, always.')
  await a.page.getByRole('button', { name: 'Share' }).click()
  await expect(a.page.getByText('Being read by the screen')).toBeVisible()
  await expect(b.page.getByText('Rain on a tin roof, always.')).toHaveCount(0)
  const { data: line } = await admin.from('room_lines').select('id').eq('room_id', room).eq('kind', 'answer').single()
  const { error } = await admin.rpc('apply_text_screen', { p_table: 'room_lines', p_id: line!.id, p_verdict: 'ok' })
  expect(error).toBeNull()
  await expect(b.page.getByText('Rain on a tin roof, always.')).toBeVisible({ timeout: 10_000 })

  // B passes; now it's B's turn to draw.
  await b.page.getByRole('button', { name: 'Pass' }).click()
  await expect(b.page.getByText('Your turn: how deep?')).toBeVisible()
  await expect(a.page.getByText('passed')).toBeVisible({ timeout: 10_000 })

  // The table ends: Keep in touch.
  await admin.from('rooms').update({
    starts_at: new Date(Date.now() - 20 * 60_000).toISOString(), ends_at: new Date(Date.now() - 1000).toISOString(),
  }).eq('id', room)
  await a.page.reload()
  await expect(a.page.getByRole('button', { name: 'Keep in touch' })).toBeVisible()

  await a.ctx.close()
  await b.ctx.close()
})
