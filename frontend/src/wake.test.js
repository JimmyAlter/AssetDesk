import { afterEach, describe, expect, it, vi } from 'vitest'
import { waitForApi } from './wake'

const ok = { ok: true }
const down = { ok: false }

afterEach(() => vi.useRealTimers())

describe('waitForApi', () => {
  it('resolves without the waking notice when the API answers right away', async () => {
    vi.useFakeTimers()
    const onSlow = vi.fn()
    await expect(waitForApi({ fetchImpl: async () => ok, onSlow })).resolves.toBe(true)
    vi.advanceTimersByTime(5000)
    expect(onSlow).not.toHaveBeenCalled()
  })

  it('retries until the API is up and reports that it was slow', async () => {
    const replies = [new Error('ECONNREFUSED'), down, ok]
    const fetchImpl = vi.fn(async () => {
      const next = replies.shift()
      if (next instanceof Error) throw next
      return next
    })
    const onSlow = vi.fn()
    const result = await waitForApi({ fetchImpl, onSlow, slowAfterMs: 0, retryMs: 1 })
    expect(result).toBe(true)
    expect(fetchImpl).toHaveBeenCalledTimes(3)
    expect(onSlow).toHaveBeenCalledTimes(1)
  })

  it('gives up after giveUpMs', async () => {
    let clock = 0
    const result = await waitForApi({
      fetchImpl: async () => down,
      now: () => clock,
      sleep: async (ms) => { clock += ms },
      retryMs: 10000,
      giveUpMs: 30000,
    })
    expect(result).toBe(false)
  })
})
