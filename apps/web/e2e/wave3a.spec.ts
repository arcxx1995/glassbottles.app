import { expect, test, type Browser } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn } from './helpers'

// Wave 3a, play together (migration 076): Night Watch, Blackout Tide, Sea
// Shanty, Constellation Night. The async screen doesn't run here: the test
// stamps verdicts, ends tables and logs runs with the service role.

test.skip(process.env.NEXT_PUBLIC_KEEPER !== 'on', 'Keeper is off in this build')

/** A fixed-offset zone where the local hour is h right now. */
function zoneAt(h: number) {
  const o = ((h - new Date().getUTCHours() + 36) % 24) - 12
  return `Etc/GMT${o > 0 ? `-${o}` : o < 0 ? `+${-o}` : ''}`
}

async function member(browser: Browser, name: string, hour?: number) {
  const u = await makeUser(name)
  await makeKeeper(u.id)
  if (hour !== undefined) {
    await admin.from('profiles').update({ timezone: zoneAt(hour), timezone_changed_at: new Date(Date.now() - 2 * 864e5).toISOString() }).eq('id', u.id)
  }
  const ctx = await browser.newContext({ reducedMotion: 'reduce', timezoneId: hour !== undefined ? zoneAt(hour) : undefined })
  const page = await ctx.newPage()
  await signIn(page, u.email)
  await page.goto('/cabin')
  await page.getByRole('heading', { level: 2 }).first().waitFor()
  const { data } = await admin.from('member_profiles').select('public_id, alias').eq('user_id', u.id).single()
  return { ...u, page, ctx, pid: data!.public_id as string, alias: data!.alias as string }
}
const end = (room: string, minutes: number) => admin.from('rooms').update({
  starts_at: new Date(Date.now() - minutes * 60_000).toISOString(), ends_at: new Date(Date.now() - 1000).toISOString(),
}).eq('id', room)
const runs = (room: string, kind: string, ids: string[]) => admin.from('activity_runs').insert(ids.map((id) => ({
  user_id: id, room_id: room, kind, goal_done: false, finished_at: new Date().toISOString(),
})))

test('Night Watch opens only at night; presets show at once, own lines once screened', async ({ browser }) => {
  await admin.from('rooms').update({ finished_at: new Date().toISOString() }).eq('kind', 'night_watch').is('finished_at', null)
  const day = await member(browser, 'watch-day', 13)
  await day.page.goto('/gatherings')
  await day.page.getByRole('heading', { name: 'Quiet Shift' }).waitFor()
  await expect(day.page.getByRole('heading', { name: 'Night Watch' })).toHaveCount(0)

  const a = await member(browser, 'watch-a', 1)
  const b = await member(browser, 'watch-b', 2)
  await a.page.goto('/gatherings')
  await a.page.getByRole('button', { name: 'Sit by the lantern' }).click()
  await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = a.page.url().split('/').pop()!
  await expect(a.page.getByText('If tonight is heavy, you can talk to someone now')).toBeVisible()
  await a.page.getByRole('button', { name: 'Making tea.' }).click()
  await a.page.getByLabel('One line of your own').fill('The fridge hums in B flat.')
  await a.page.getByRole('button', { name: 'Say', exact: true }).click()
  await expect(a.page.getByText('being read by the screen')).toBeVisible()

  await b.page.goto('/gatherings')
  await expect(b.page.getByText('One person is keeping watch.')).toBeVisible()
  await b.page.getByRole('button', { name: 'Sit by the lantern' }).click()
  await b.page.waitForURL(`**/gatherings/${room}`)
  await expect(b.page.getByText('Making tea.', { exact: false }).last()).toBeVisible()
  await expect(b.page.getByText('The fridge hums in B flat.')).toHaveCount(0)
  await admin.from('room_lines').update({ screen: 'ok' }).eq('room_id', room).eq('kind', 'watch')
  await b.page.reload()
  await expect(b.page.getByText('The fridge hums in B flat.')).toBeVisible()
  for (const m of [day, a, b]) await m.ctx.close()
})

test('Blackout Tide: keep words, the gallery shows everyone’s poem, kept in the Cabin', async ({ browser }) => {
  await admin.from('rooms').update({ finished_at: new Date().toISOString() }).eq('kind', 'blackout_tide').is('starts_at', null)
  const a = await member(browser, 'black-a')
  const b = await member(browser, 'black-b')
  await a.page.goto('/gatherings')
  await a.page.getByRole('button', { name: 'Join a Blackout Tide' }).click()
  await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = a.page.url().split('/').pop()!
  await b.page.goto('/gatherings')
  await b.page.getByRole('button', { name: 'Join a Blackout Tide' }).click()
  await b.page.waitForURL(`**/gatherings/${room}`)
  await a.page.getByRole('button', { name: 'Begin' }).click()

  const page = a.page.getByRole('group', { name: 'The page' })
  await expect(page).toBeVisible({ timeout: 10_000 })
  const words = page.getByRole('button')
  await words.nth(0).click()
  await words.nth(2).click()
  await expect(a.page.getByText('2 kept', { exact: false })).toBeVisible()
  await b.page.getByRole('group', { name: 'The page' }).getByRole('button').nth(1).click()
  await expect.poll(async () => (await admin.from('blackout_poems').select('user_id').eq('room_id', room)).data?.length ?? 0).toBe(2)

  await end(room, 11)
  await a.page.reload()
  await expect(a.page.getByLabel('Your poem')).toBeVisible()
  await expect(a.page.getByLabel(`${b.alias}’s poem`)).toBeVisible()
  await runs(room, 'blackout_tide', [a.id, b.id])
  await a.page.goto('/cabin')
  await expect(a.page.getByRole('heading', { name: 'Blackout poems' })).toBeVisible()
  await a.ctx.close()
  await b.ctx.close()
})

test('Sea Shanty: claim an instrument, the other player sees the beats; the loop is kept', async ({ browser }) => {
  await admin.from('rooms').update({ finished_at: new Date().toISOString() }).eq('kind', 'sea_shanty').is('starts_at', null)
  const a = await member(browser, 'shanty-a')
  const b = await member(browser, 'shanty-b')
  await a.page.goto('/gatherings')
  await a.page.getByRole('button', { name: 'Join a Sea Shanty' }).click()
  await a.page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = a.page.url().split('/').pop()!
  await b.page.goto('/gatherings')
  await b.page.getByRole('button', { name: 'Join a Sea Shanty' }).click()
  await b.page.waitForURL(`**/gatherings/${room}`)
  await a.page.getByRole('button', { name: 'Begin' }).click()

  await a.page.getByRole('button', { name: 'Bell buoy, beat 1', exact: true }).click({ timeout: 10_000 })
  await a.page.getByRole('button', { name: 'Bell buoy, beat 5', exact: true }).click()
  await expect(b.page.getByRole('button', { name: 'Bell buoy, beat 5, on', exact: true })).toBeVisible({ timeout: 10_000 })
  await expect(b.page.getByRole('button', { name: 'Bell buoy, beat 2', exact: true })).toBeDisabled()
  await b.page.getByRole('button', { name: 'Foghorn bass, beat 3', exact: true }).click()
  await expect(a.page.getByRole('button', { name: 'Foghorn bass, beat 3, on', exact: true })).toBeVisible({ timeout: 10_000 })

  await end(room, 11)
  await runs(room, 'sea_shanty', [a.id, b.id])
  await a.page.goto('/cabin')
  await expect(a.page.getByRole('heading', { name: 'Shanties' })).toBeVisible()
  await expect(a.page.getByRole('button', { name: /Play the shanty from/ })).toBeVisible()
  await a.ctx.close()
  await b.ctx.close()
})

test('Constellation Night: three join stars, name them, myths show once screened', async ({ browser }) => {
  await admin.from('rooms').update({ finished_at: new Date().toISOString() }).eq('kind', 'constellation').is('starts_at', null)
  const ms = [await member(browser, 'star-a'), await member(browser, 'star-b'), await member(browser, 'star-c')]
  await ms[0].page.goto('/gatherings')
  await ms[0].page.getByRole('button', { name: 'Join Constellation Night' }).click()
  await ms[0].page.waitForURL(/\/gatherings\/[0-9a-f-]{36}$/)
  const room = ms[0].page.url().split('/').pop()!
  for (const m of ms.slice(1)) {
    await m.page.goto('/gatherings')
    await m.page.getByRole('button', { name: 'Join Constellation Night' }).click()
    await m.page.waitForURL(`**/gatherings/${room}`)
  }
  await ms[0].page.getByRole('button', { name: 'Begin' }).click()

  const a = ms[0].page
  await a.getByRole('button', { name: 'Star 1', exact: true }).click({ timeout: 10_000 })
  await a.getByRole('button', { name: 'Star 7', exact: true }).click()
  await a.getByRole('button', { name: 'Star 12', exact: true }).click()
  await a.getByRole('button', { name: 'Save my shape' }).click()
  await a.getByLabel('Its name').fill('The Kettle')
  await a.getByLabel('Its myth, in one line').fill('It boils once a year, when the sea is cold.')
  await a.getByRole('button', { name: 'Name it' }).click()
  await expect(a.getByText('Your name and myth are being read by the screen.')).toBeVisible()

  const b = ms[1].page
  await b.reload()
  await expect(b.getByRole('button', { name: 'The Kettle' })).toHaveCount(0)
  await admin.from('room_lines').update({ screen: 'ok' }).eq('room_id', room).eq('kind', 'myth')
  await b.reload()
  await b.getByRole('button', { name: 'The Kettle' }).click()
  await expect(b.getByText('It boils once a year, when the sea is cold.')).toBeVisible()

  await end(room, 16)
  await runs(room, 'constellation', ms.map((m) => m.id))
  await b.goto('/cabin')
  await expect(b.getByRole('heading', { name: 'Skies' })).toBeVisible()
  for (const m of ms) await m.ctx.close()
})
