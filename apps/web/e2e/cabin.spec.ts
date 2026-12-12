import { expect, test } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn, stubCheck } from './helpers'

// The Cabin (migration 067). The note's async screen (screen-bottle) doesn't
// run without the edge runtime, so a pinned note stays "being read" here;
// the verdicts themselves are covered by supabase/tests/067.

test.skip(process.env.NEXT_PUBLIC_KEEPER !== 'on', 'Keeper is off in this build')

test('a member gets a Cabin, dresses their creature and pins a note', async ({ page }) => {
  const me = await makeUser('cabin')
  await makeKeeper(me.id)
  await signIn(page, me.email)
  await page.getByRole('link', { name: 'Cabin' }).click()
  await expect(page).toHaveURL(/\/cabin$/)

  // A generated two-word name, and one chance to change it.
  const name = page.getByRole('heading', { level: 2 }).first()
  await expect(name).toHaveText(/^\S+ \S+$/)
  const first = await name.textContent()
  await page.getByRole('button', { name: 'Ask the sea for another name' }).click()
  await page.getByRole('button', { name: 'New name' }).click()
  await expect(page.getByRole('button', { name: 'New name' })).toHaveCount(0)
  // The confirm closes once the reroll is back; the row follows.
  await expect
    .poll(async () => (await admin.from('member_profiles').select('alias_rerolls').eq('user_id', me.id).single()).data?.alias_rerolls)
    .toBe(1)
  const { data: row } = await admin.from('member_profiles').select('alias, alias_rerolls').eq('user_id', me.id).single()
  await expect(name).toHaveText(row!.alias)
  expect(first).not.toBeNull()

  // Avatar: pick a heron in a beret and save.
  await page.getByRole('button', { name: 'Avatar' }).click()
  const dialog = page.getByRole('dialog')
  await dialog.getByRole('button', { name: 'Heron', exact: true }).click()
  await dialog.getByRole('button', { name: 'Beret', exact: true }).click()
  await dialog.getByRole('button', { name: 'Save avatar' }).click()
  await expect(dialog).toHaveCount(0)
  const { data: saved } = await admin.from('member_profiles').select('avatar').eq('user_id', me.id).single()
  expect(saved?.avatar).toMatchObject({ species: 'heron', hat: 'beret' })

  // Blanket colour.
  await page.getByRole('button', { name: 'rose blanket' }).click()
  await expect(page.getByRole('button', { name: 'rose blanket' })).toHaveAttribute('aria-pressed', 'true')

  // A note the live filter refuses never reaches the server.
  await page.getByRole('button', { name: 'Pin a note' }).click()
  await stubCheck(page, { verdict: 'held', reason: 'contact' })
  await dialog.getByLabel('Your note').fill('find me at example dot com')
  await dialog.getByRole('button', { name: 'Pin it up' }).click()
  await expect(dialog.getByText(/Cabins stay anonymous/)).toBeVisible()
  expect((await admin.from('cabin_notes').select('id').eq('owner_id', me.id)).data).toHaveLength(0)

  // A fine one is pinned and waits for the screen.
  await stubCheck(page, { verdict: 'ok' })
  await dialog.getByLabel('Your note').fill('I like rain on the hull.')
  await dialog.getByRole('button', { name: 'Pin it up' }).click()
  await expect(dialog).toHaveCount(0)
  await expect(page.getByText('I like rain on the hull.')).toBeVisible()
  await expect(page.getByText('Being read by the screen')).toBeVisible()
})

test('a free user finds a peek and the plans, not a Cabin', async ({ page }) => {
  const me = await makeUser('cabin-free')
  await signIn(page, me.email)
  await page.goto('/cabin')
  await expect(page.getByText('A room of your own, below deck')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Avatar' })).toHaveCount(0)
  expect((await admin.from('member_profiles').select('user_id').eq('user_id', me.id)).data).toHaveLength(0)
})
