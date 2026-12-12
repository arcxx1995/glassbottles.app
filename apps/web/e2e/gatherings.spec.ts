import { expect, test, type Browser } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn } from './helpers'

// Gatherings (migration 068): Quiet Shift, lanterns, drifting away, Keep in
// touch → crew. Two people, two browsers. Room times are moved with the
// service role instead of waiting for the hour.

test.skip(process.env.NEXT_PUBLIC_KEEPER !== 'on', 'Keeper is off in this build')

async function member(browser: Browser, name: string) {
  const u = await makeUser(name)
  await makeKeeper(u.id)
  const ctx = await browser.newContext({ reducedMotion: 'reduce' })
  const page = await ctx.newPage()
  await signIn(page, u.email)
  return { ...u, page, ctx }
}

// Earlier runs in the same half-hour slot leave people seated in its room:
// empty them so each test starts with its own desks.
async function emptyShiftRooms() {
  const { data: rooms } = await admin.from('rooms').select('id').eq('kind', 'quiet_shift').is('finished_at', null)
  const ids = (rooms ?? []).map((r) => r.id)
  if (ids.length) await admin.from('room_members').update({ left_at: new Date().toISOString() }).in('room_id', ids).is('left_at', null)
}

async function moveRoom(room: string, startsIn: number, endsIn: number) {
  const at = (m: number) => new Date(Date.now() + m * 60_000).toISOString()
  const { error } = await admin.from('rooms').update({ starts_at: at(startsIn), ends_at: at(endsIn) }).eq('id', room)
  if (error) throw error
}

test('two members share a Quiet Shift and become crew', async ({ browser }) => {
  await emptyShiftRooms()
  const a = await member(browser, 'shift-a')
  const b = await member(browser, 'shift-b')

  await a.page.getByRole('link', { name: 'Gather' }).click()
  await a.page.getByRole('button', { name: 'Take a desk' }).click()
  await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = a.page.url().split('/').pop()!

  await b.page.goto('/gatherings')
  await b.page.getByRole('button', { name: 'Take a desk' }).click()
  await b.page.waitForURL(`**/gatherings/${room}`)
  await expect(b.page.getByLabel('Desks in this room').getByRole('figure')).toHaveCount(2)

  // The shift is on. A sets a private goal and lights their lantern; B sees
  // the lantern (a Realtime hint, well before the 30 s poll) but not the goal.
  await moveRoom(room, -1, 20)
  await a.page.reload()
  await a.page.getByLabel(/Your goal/).fill('reply to two emails')
  await a.page.getByLabel(/Your goal/).press('Enter')
  await a.page.getByRole('button', { name: 'I did it' }).click()
  await expect(a.page.getByRole('button', { name: 'Lantern lit' })).toBeVisible()
  await expect(b.page.getByText(/, lantern lit/)).toHaveCount(1, { timeout: 10_000 })
  await expect(b.page.getByText('reply to two emails')).toHaveCount(0)

  // The shift ends. A taps B: B learns nothing until B taps back.
  await moveRoom(room, -25, -0.05)
  await a.page.reload()
  await b.page.reload()
  await a.page.getByRole('button', { name: 'Keep in touch' }).click()
  await expect(a.page.getByText('Waiting quietly')).toBeVisible()
  await expect(b.page.getByText('Waiting quietly')).toHaveCount(0)
  await b.page.getByRole('button', { name: 'Keep in touch' }).click()
  await expect(b.page.getByText('Crew', { exact: true })).toBeVisible()

  // Both find each other in their Cabin's crew list.
  const { data: aliases } = await admin.from('member_profiles').select('user_id, alias').in('user_id', [a.id, b.id])
  const alias = (id: string) => aliases!.find((r) => r.user_id === id)!.alias
  await a.page.goto('/cabin')
  await expect(a.page.getByText(alias(b.id))).toBeVisible()
  await b.page.goto('/cabin')
  await expect(b.page.getByText(alias(a.id))).toBeVisible()

  // Removing is quiet and mutual.
  await b.page.getByRole('button', { name: `Remove ${alias(a.id)} from your crew` }).click()
  await b.page.getByRole('button', { name: /Remove, quietly/ }).click()
  await expect(b.page.getByText(alias(a.id))).toHaveCount(0)
  await a.page.reload()
  await expect(a.page.getByText(alias(b.id))).toHaveCount(0)

  await a.ctx.close()
  await b.ctx.close()
})

test('drifting away leaves silently', async ({ browser }) => {
  await emptyShiftRooms()
  const a = await member(browser, 'drift-a')
  const b = await member(browser, 'drift-b')
  await a.page.goto('/gatherings')
  await a.page.getByRole('button', { name: 'Start one now' }).click()
  await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = a.page.url().split('/').pop()!

  // B walks in from the lobby list.
  await b.page.goto('/gatherings')
  await b.page.locator(`li[data-room="${room}"]`).getByRole('button', { name: 'Join' }).click()
  await b.page.waitForURL(`**/gatherings/${room}`)
  await expect(a.page.getByLabel('Desks in this room').getByRole('figure')).toHaveCount(2, { timeout: 10_000 })

  await b.page.getByRole('button', { name: 'Drift away' }).click()
  await b.page.waitForURL('**/gatherings')
  await expect(a.page.getByLabel('Desks in this room').getByRole('figure')).toHaveCount(1, { timeout: 10_000 })
  await a.ctx.close()
  await b.ctx.close()
})

test('a free user finds the plans, not a room', async ({ page }) => {
  const u = await makeUser('gather-free')
  await signIn(page, u.email)
  await page.goto('/gatherings')
  await expect(page.getByText('Company, without the small talk')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Take a desk' })).toHaveCount(0)
})
