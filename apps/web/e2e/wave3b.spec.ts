import { expect, test, type Browser, type Page } from '@playwright/test'
import { admin, makeKeeper, makeUser, signIn } from './helpers'

// Wave 3b (migration 077): Quiz Against the Sea and Echoes. Quiz rooms open
// on the evening clock, so the test seats players in a running quiz with the
// service role. The async screen doesn't run: verdicts are stamped here.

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
  return { ...u, page, ctx, alias: data!.alias as string }
}
const iso = (ms: number) => new Date(Date.now() + ms).toISOString()

async function drawLine(page: Page) {
  const box = (await page.getByRole('img', { name: /Your drawing/ }).boundingBox())!
  await page.mouse.move(box.x + box.width * 0.2, box.y + box.height * 0.3)
  await page.mouse.down()
  for (let i = 1; i <= 8; i++) await page.mouse.move(box.x + box.width * (0.2 + i * 0.07), box.y + box.height * (0.3 + i * 0.04))
  await page.mouse.up()
}

test('Quiz Against the Sea: the team sees each other’s picks, then the answer', async ({ browser }) => {
  const a = await member(browser, 'quiz-a')
  const b = await member(browser, 'quiz-b')
  await a.page.goto('/gatherings')
  await expect(a.page.getByRole('heading', { name: 'Quiz Against the Sea' })).toBeVisible()

  const { data: room } = await admin.from('rooms')
    .insert({ kind: 'quiz', length_min: 6, starts_at: iso(-2000), ends_at: iso(328_000), cap: 6 }).select('id').single()
  const { data: qs } = await admin.from('quiz_questions').select('id').eq('retired', false).limit(10)
  await admin.from('room_quiz').insert(qs!.map((q, i) => ({ room_id: room!.id, seq: i, question_id: q.id })))
  await admin.from('room_members').insert([a, b].map((m) => ({ room_id: room!.id, user_id: m.id })))

  await a.page.goto(`/gatherings/${room!.id}`)
  await b.page.goto(`/gatherings/${room!.id}`)
  await expect(a.page.getByText('Question 1 of 10')).toBeVisible()
  const options = a.page.getByRole('radiogroup', { name: 'Your answer' }).getByRole('radio')
  await options.nth(1).click()
  await expect(options.nth(1)).toHaveAttribute('aria-checked', 'true')
  await a.page.getByRole('button', { name: 'I know this one' }).click()
  await expect(b.page.getByRole('radio').nth(1)).toContainText(a.alias, { timeout: 10_000 })
  await expect(b.page.getByText(`${a.alias}: I know this one`)).toBeVisible()

  // Thirty seconds on: question 1 shows its answer and the team's pick.
  await admin.from('rooms').update({ starts_at: iso(-32_000), ends_at: iso(298_000) }).eq('id', room!.id)
  await a.page.reload()
  await expect(a.page.getByText('Question 2 of 10')).toBeVisible()
  await expect(a.page.getByRole('list', { name: 'Answers so far' }).getByRole('listitem')).toHaveCount(1)
  await a.ctx.close()
  await b.ctx.close()
})

test('Echoes: four players draw and describe in turn; everyone gets the reel', async ({ browser }) => {
  await admin.from('echo_chains').update({ finished_at: new Date().toISOString() }).is('finished_at', null)
  const ms = [await member(browser, 'echo-a'), await member(browser, 'echo-b'), await member(browser, 'echo-c'), await member(browser, 'echo-d')]
  for (const m of ms) {
    await m.page.goto('/echoes')
    await m.page.getByRole('button', { name: 'Join a chain' }).click()
    await expect(m.page.getByRole('button', { name: 'Step away from this chain' })).toBeVisible()
  }
  const ok = async (seq: number) => {
    const { data: t } = await admin.from('echo_turns').select('id').eq('seq', seq).order('started_at', { ascending: false }).limit(1).single()
    const { error } = await admin.rpc('apply_text_screen', { p_table: 'echo_turns', p_id: t!.id, p_verdict: 'ok' })
    expect(error).toBeNull()
  }

  // A draws the prompt.
  const [a, b, c, d] = ms.map((m) => m.page)
  await a.reload()
  await expect(a.getByText(/Your turn/)).toBeVisible()
  await drawLine(a)
  await a.getByRole('button', { name: 'Send my drawing' }).click()
  await expect(a.getByText('Being read by the screen', { exact: false })).toBeVisible()
  await b.reload()
  await expect(b.getByText(/Your turn/)).toHaveCount(0)
  await ok(0)

  // B describes A's drawing.
  await b.reload()
  await expect(b.getByRole('img', { name: 'The drawing handed to you' })).toBeVisible()
  await b.getByLabel('Your line').fill('A gull asleep on a wave')
  await b.getByRole('button', { name: 'Send my line' }).click()
  await expect(b.getByText('Being read by the screen', { exact: false })).toBeVisible()
  await ok(1)

  // C draws B's line; D describes C's drawing.
  await c.reload()
  await expect(c.getByText('A gull asleep on a wave')).toBeVisible()
  await drawLine(c)
  await c.getByRole('button', { name: 'Send my drawing' }).click()
  await expect(c.getByText('Being read by the screen', { exact: false })).toBeVisible()
  await ok(2)
  await d.reload()
  await d.getByLabel('Your line').fill('A bird dreaming of fish')
  await d.getByRole('button', { name: 'Send my line' }).click()
  await expect(d.getByText('Being read by the screen', { exact: false })).toBeVisible()
  await ok(3)

  await a.reload()
  await expect(a.getByRole('heading', { name: 'Finished reels' })).toBeVisible()
  await expect(a.getByText('A bird dreaming of fish')).toBeVisible()
  await a.goto('/cabin')
  await expect(a.getByRole('heading', { name: 'Echoes' })).toBeVisible()
  for (const m of ms) await m.ctx.close()
})
