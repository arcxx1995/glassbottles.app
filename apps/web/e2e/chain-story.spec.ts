import { expect, test, type Browser } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn } from './helpers'

// Chain Story (migration 071): three writers, a minute a turn, lines shown
// once screened, the story kept in each Cabin. Time is moved with the service
// role; the screen's verdict goes through apply_text_screen.

test.skip(process.env.NEXT_PUBLIC_KEEPER !== 'on', 'Keeper is off in this build')

async function member(browser: Browser, name: string) {
  const u = await makeUser(name)
  await makeKeeper(u.id)
  const ctx = await browser.newContext({ reducedMotion: 'reduce' })
  const page = await ctx.newPage()
  await signIn(page, u.email)
  return { ...u, page, ctx }
}

async function screenOk(room: string) {
  const { data } = await admin.from('room_lines').select('id').eq('room_id', room).is('screen', null)
  for (const l of data ?? []) await admin.rpc('apply_text_screen', { p_table: 'room_lines', p_id: l.id, p_verdict: 'ok' })
}

test('three members write a story together and keep it', async ({ browser }) => {
  await admin.from('rooms').update({ finished_at: new Date().toISOString() }).eq('kind', 'chain_story').is('starts_at', null)
  const [a, b, c] = [await member(browser, 'story-a'), await member(browser, 'story-b'), await member(browser, 'story-c')]

  await a.page.goto('/gatherings')
  await a.page.getByRole('button', { name: 'Join a story table' }).click()
  await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = a.page.url().split('/').pop()!
  for (const m of [b, c]) {
    await m.page.goto('/gatherings')
    await m.page.getByRole('button', { name: 'Join a story table' }).click()
    await m.page.waitForURL(`**/gatherings/${room}`)
  }
  await c.page.getByRole('button', { name: 'Begin' }).click()

  // A sat first, so A writes first.
  await expect(a.page.getByLabel('Your line')).toBeVisible({ timeout: 10_000 })
  await expect(b.page.getByText(/is writing/)).toBeVisible({ timeout: 10_000 })
  await a.page.getByLabel('Your line').fill('She opened the jar, and the fog said thank you.')
  await a.page.getByRole('button', { name: 'Add' }).click()
  await expect(a.page.getByText('Being read by the screen')).toBeVisible()
  await expect(b.page.getByText('She opened the jar')).toHaveCount(0)
  await screenOk(room)
  await expect(b.page.getByText('She opened the jar, and the fog said thank you.')).toBeVisible({ timeout: 10_000 })

  // A minute on: B's turn.
  const { data: r } = await admin.from('rooms').select('starts_at, ends_at').eq('id', room).single()
  const back = (iso: string, ms: number) => new Date(new Date(iso).getTime() - ms).toISOString()
  await admin.from('rooms').update({ starts_at: back(r!.starts_at, 61_000), ends_at: back(r!.ends_at, 61_000) }).eq('id', room)
  await b.page.reload()
  await b.page.getByLabel('Your line').fill('The fog had been waiting a long time for someone to ask.')
  await b.page.getByRole('button', { name: 'Add' }).click()
  await expect(b.page.getByText('Being read by the screen')).toBeVisible()
  await screenOk(room)

  // The story ends and becomes a keepsake.
  await admin.from('rooms').update({
    starts_at: new Date(Date.now() - 20 * 60_000).toISOString(), ends_at: new Date(Date.now() - 1000).toISOString(),
  }).eq('id', room)
  // What the close-rooms cron does for those who stayed.
  const { error } = await admin.from('activity_runs').insert([a, b, c].map((m) => ({
    user_id: m.id, room_id: room, kind: 'chain_story', goal_done: false, finished_at: new Date().toISOString(),
  })))
  expect(error).toBeNull()
  await c.page.goto('/cabin')
  await c.page.getByText('Stories you wrote together').waitFor()
  await c.page.locator('summary').first().click()
  await expect(c.page.getByText('The fog had been waiting a long time for someone to ask.')).toBeVisible()

  for (const m of [a, b, c]) await m.ctx.close()
})
