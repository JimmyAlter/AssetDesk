import { useEffect, useState } from 'react'
import { waitForApi } from '../wake'

// Shown while the free Render instance boots after sleeping.
const WakeNotice = () => {
  const [state, setState] = useState('checking')

  useEffect(() => {
    let cancelled = false
    waitForApi({ onSlow: () => { if (!cancelled) setState('waking') } })
      .then((up) => { if (!cancelled) setState(up ? 'up' : 'down') })
    return () => { cancelled = true }
  }, [])

  if (state === 'waking') {
    return (
      <div className="wake-notice" role="status" aria-live="polite">
        <span className="wake-notice__dot" aria-hidden="true" />
        Waking up the server… The demo API sleeps when idle and takes about 20 seconds to start.
      </div>
    )
  }
  if (state === 'down') {
    return (
      <div className="wake-notice wake-notice--error" role="alert">
        The API is not answering. Reload the page in a minute to try again.
      </div>
    )
  }
  return null
}

export default WakeNotice
