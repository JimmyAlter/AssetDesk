import { API_URL } from './api'

// The demo API runs on Render's free plan, which sleeps when idle and takes
// around 15-20 s to start again. waitForApi pings /api/health until it answers
// and calls onSlow once if the first answer takes longer than slowAfterMs, so
// the UI can say the server is waking up instead of looking frozen.
export const waitForApi = async ({
  fetchImpl = fetch,
  onSlow = () => {},
  slowAfterMs = 1500,
  retryMs = 2000,
  giveUpMs = 90000,
  now = Date.now,
  sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
} = {}) => {
  const started = now()
  const slowTimer = setTimeout(onSlow, slowAfterMs)
  try {
    for (;;) {
      try {
        const res = await fetchImpl(`${API_URL}/api/health`)
        if (res.ok) return true
      } catch {
        // Not up yet; Render answers with a connection error or a 5xx while booting.
      }
      if (now() - started >= giveUpMs) return false
      await sleep(retryMs)
    }
  } finally {
    clearTimeout(slowTimer)
  }
}
