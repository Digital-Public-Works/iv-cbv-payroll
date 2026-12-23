import { Controller } from "@hotwired/stimulus"
import CSRF from "../utilities/csrf"
import { cbvFlowHeaders } from "../utilities/cbvFlowBinding"

// poll every 2s for 30s, then every 5s for the longer running queries
export const FAST_INTERVAL_MS = 2000
export const SLOW_INTERVAL_MS = 5000
export const FAST_PERIOD_MS = 30000

export default class extends Controller {
  static values = { url: String }
  headers = { Accept: "text/vnd.turbo-stream.html" }

  connect() {
    this.startedAt = Date.now()
    this.stopped = false
    this.schedule()
  }

  disconnect() {
    this.stopped = true
    clearTimeout(this.timeout)
  }

  schedule() {
    if (this.stopped) return

    const elapsed = Date.now() - this.startedAt
    const delay = elapsed < FAST_PERIOD_MS ? FAST_INTERVAL_MS : SLOW_INTERVAL_MS
    this.timeout = setTimeout(() => this.poll(), delay)
  }

  async poll() {
    let redirecting = false
    try {
      const response = await fetch(this.urlValue, {
        headers: { ...this.headers, "X-CSRF-Token": CSRF.token, ...cbvFlowHeaders() },
        method: "PATCH",
      })
      const html = await response.text()
      // on redirect stop polling to ensure that the target page loads before the turboframe gets another command
      redirecting = html.includes('turbo-stream action="redirect')
      Turbo.renderStreamMessage(html)
    } catch (error) {
      // A failed request (e.g. a network blip) is retried on the next poll.
      console.warn("Sync status poll failed", error)
    } finally {
      if (!redirecting) this.schedule()
    }
  }
}
