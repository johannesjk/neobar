import { expect, mock, test } from 'claude-code/testing'

const LIMITS = [
  { kind: 'five_hour', percentUsed: 23.5, resetsAt: '2030-01-01T10:00:00.000Z' },
  { kind: 'seven_day', percentUsed: 61, resetsAt: '2030-01-04T10:00:00.000Z' },
  { kind: 'spend_limit', percentUsed: 5 },
]
const context = { window: 200000 }

test('fresh limits are written in one step, without the estimated one', async ($, on) => {
  const written: { path: string; text: string }[] = []
  const moved: string[] = []
  mock.env(on, { HOME: '/home/test' })
  on('session.measure', (_, e) => ({ changed: e.changed }))
  mock.clock(on, { now: 1000 })
  on('session.id', () => ({ value: 'abc' }))
  on('fs.write', (_, e) => {
    written.push({ path: e.path, text: String(e.text) })
    return { value: undefined }
  })
  on('fs.rename', (_, e) => {
    moved.push(e.to)
    return { value: undefined }
  })

  await $.session.measure({ context, rateLimits: LIMITS, changed: ['rateLimits'] })
  await $.session.measure({ context, rateLimits: LIMITS, changed: ['context'] })
  await $.session.measure({ context, rateLimits: [], changed: ['cost'] })

  expect(written.length).toEqual(1)
  expect(written[0]?.path).toEqual('/home/test/.claude/touchbar-status/draft-abc.json')
  expect(JSON.parse(written[0]?.text ?? '')).toEqual({ measuredAt: 1000, limits: LIMITS.slice(0, 2) })
  expect(moved).toEqual(['/home/test/.claude/touchbar-status/usage.json'])
})

test('a write that fails leaves the session alone', async ($, on) => {
  mock.env(on, { HOME: '/home/test' })
  on('session.measure', (_, e) => ({ changed: e.changed }))
  mock.clock(on, { now: 1000 })
  on('session.id', () => ({ value: 'abc' }))
  on('fs.write', () => ({ deny: 'read only' }))

  const result = await $.session.measure({ context, rateLimits: LIMITS, changed: ['cost'] })
  expect(result.changed).toEqual(['cost'])
})
