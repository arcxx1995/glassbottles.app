import { expect, test, type Browser, type Page } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn } from './helpers'

// Sand Drawing (migration 072): two people draw together, strokes arrive live,
// undo, and a drawing is kept only after the screen passes it. The close-rooms
// cron and the vision screen don't run here: the test does their part.

test.skip(process.env.NEXT_PUBLIC_KEEPER !== 'on', 'Keeper is off in this build')

async function member(browser: Browser, name: string) {
  const u = await makeUser(name)
  await makeKeeper(u.id)
  const ctx = await browser.newContext({ reducedMotion: 'reduce' })
  const page = await ctx.newPage()
  await signIn(page, u.email)
  return { ...u, page, ctx }
}

async function drawLine(page: Page, from: [number, number], to: [number, number]) {
  const box = (await page.getByRole('img', { name: /Shared sand drawing/ }).boundingBox())!
  const at = ([x, y]: [number, number]) => [box.x + box.width * x, box.y + box.height * y] as const
  await page.mouse.move(...at(from))
  await page.mouse.down()
  for (let i = 1; i <= 8; i++) {
    await page.mouse.move(...at([from[0] + ((to[0] - from[0]) * i) / 8, from[1] + ((to[1] - from[1]) * i) / 8]))
  }
  await page.mouse.up()
}

test('two members draw together and keep the drawing', async ({ browser }) => {
  await admin.from('rooms').update({ finished_at: new Date().toISOString() }).eq('kind', 'sand_drawing').is('starts_at', null)
  const a = await member(browser, 'sand-a')
  const b = await member(browser, 'sand-b')

  await a.page.goto('/gatherings')
  await a.page.getByRole('button', { name: 'Join a drawing table' }).click()
  await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = a.page.url().split('/').pop()!
  await b.page.goto('/gatherings')
  await b.page.getByRole('button', { name: 'Join a drawing table' }).click()
  await b.page.waitForURL(`**/gatherings/${room}`)
  await a.page.getByRole('button', { name: 'Begin' }).click()

  await expect(a.page.getByText('Draw together')).toBeVisible({ timeout: 10_000 })
  await a.page.getByRole('radio', { name: 'Coral' }).click()
  await drawLine(a.page, [0.2, 0.2], [0.8, 0.6])
  await expect(b.page.getByRole('img', { name: 'Shared sand drawing, 1 strokes' })).toBeVisible({ timeout: 10_000 })
  await drawLine(b.page, [0.3, 0.8], [0.7, 0.8])
  await expect(a.page.getByRole('img', { name: 'Shared sand drawing, 2 strokes' })).toBeVisible({ timeout: 10_000 })

  // B undoes their own stroke only.
  await b.page.getByRole('button', { name: 'Undo' }).click()
  await expect(a.page.getByRole('img', { name: 'Shared sand drawing, 1 strokes' })).toBeVisible({ timeout: 10_000 })
  const { data: kept } = await admin.from('room_strokes').select('color, points').eq('room_id', room).is('undone_at', null)
  expect(kept).toHaveLength(1)
  expect(kept![0].color).toBe(1)

  // The cron's part: the drawing is snapshotted; then the screen passes it.
  await admin.from('rooms').update({
    starts_at: new Date(Date.now() - 11 * 60_000).toISOString(), ends_at: new Date(Date.now() - 1000).toISOString(),
    finished_at: new Date().toISOString(),
  }).eq('id', room)
  const { data: drawing } = await admin.from('drawings')
    .insert({ room_id: room, prompt: 'test', strokes: kept!.map((s) => ({ c: s.color, p: s.points })) }).select('id').single()
  await admin.from('activity_runs').insert([a, b].map((m) => ({
    user_id: m.id, room_id: room, kind: 'sand_drawing', goal_done: false, finished_at: new Date().toISOString(),
  })))
  await a.page.goto('/cabin')
  await expect(a.page.getByText('Drawings in the sand')).toHaveCount(0)
  const { error } = await admin.rpc('apply_drawing_screen', { p_id: drawing!.id, p_verdict: 'ok' })
  expect(error).toBeNull()
  await a.page.reload()
  await expect(a.page.getByRole('img', { name: 'Sand drawing: test' })).toBeVisible()

  await a.ctx.close()
  await b.ctx.close()
})
