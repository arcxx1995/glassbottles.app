import { describe, expect, it } from 'vitest'
import { rollChore } from './wave1'

describe('chore dice', () => {
  const chores = [{ id: 'a' }, { id: 'b' }, { id: 'c' }]
  it('never rolls the same chore twice running', () => {
    for (let i = 0; i < 50; i++) expect(rollChore(chores, 'b')?.id).not.toBe('b')
  })
  it('handles one and none', () => {
    expect(rollChore([{ id: 'a' }], 'a')?.id).toBe('a')
    expect(rollChore([], null)).toBeNull()
    expect(rollChore(chores, null, () => 0.99)?.id).toBe('c')
  })
})
