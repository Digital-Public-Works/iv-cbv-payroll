import { describe, beforeEach, afterEach, it, expect, vi } from "vitest"
import { Application } from "@hotwired/stimulus"
import PollingController, {
  FAST_INTERVAL_MS,
  SLOW_INTERVAL_MS,
  FAST_PERIOD_MS,
} from "@js/controllers/polling_controller"

const respondWith = (html) => ({ text: () => Promise.resolve(html) })

describe("PollingController", () => {
  let application

  const mount = async () => {
    document.body.innerHTML = `<div data-controller="polling" data-polling-url-value="/cbv/synchronizations"></div>`
    await vi.advanceTimersByTimeAsync(0)
  }

  beforeEach(() => {
    vi.useFakeTimers()
    fetch.mockReset()
    fetch.mockResolvedValue(respondWith('<turbo-stream action="replace"></turbo-stream>'))
    globalThis.Turbo = { renderStreamMessage: vi.fn() }
    application = Application.start()
    application.register("polling", PollingController)
  })

  afterEach(() => {
    application.stop()
    document.body.innerHTML = ""
    vi.useRealTimers()
    delete globalThis.Turbo
  })

  it("polls with a PATCH and renders the turbo stream it gets back", async () => {
    await mount()
    await vi.advanceTimersByTimeAsync(FAST_INTERVAL_MS)

    expect(fetch).toHaveBeenCalledTimes(1)
    expect(fetch.mock.calls[0][0]).toBe("/cbv/synchronizations")
    expect(fetch.mock.calls[0][1].method).toBe("PATCH")
    expect(Turbo.renderStreamMessage).toHaveBeenCalledTimes(1)
  })

  it("polls every 2 seconds at first, then every 5 seconds", async () => {
    await mount()
    await vi.advanceTimersByTimeAsync(FAST_PERIOD_MS)
    expect(fetch).toHaveBeenCalledTimes(FAST_PERIOD_MS / FAST_INTERVAL_MS)

    fetch.mockClear()
    await vi.advanceTimersByTimeAsync(SLOW_INTERVAL_MS * 4)
    expect(fetch).toHaveBeenCalledTimes(4)
  })

  it("waits for a slow response before polling again", async () => {
    let finish
    fetch.mockImplementationOnce(() => new Promise((resolve) => (finish = resolve)))
    await mount()

    await vi.advanceTimersByTimeAsync(FAST_INTERVAL_MS * 5)
    expect(fetch).toHaveBeenCalledTimes(1)

    finish(respondWith(""))
    await vi.advanceTimersByTimeAsync(FAST_INTERVAL_MS)
    expect(fetch).toHaveBeenCalledTimes(2)
  })

  it("stops polling once told to redirect", async () => {
    fetch.mockResolvedValue(
      respondWith('<turbo-stream action="redirect" target="/next"></turbo-stream>')
    )
    await mount()

    await vi.advanceTimersByTimeAsync(FAST_INTERVAL_MS * 5)
    expect(fetch).toHaveBeenCalledTimes(1)
    expect(Turbo.renderStreamMessage).toHaveBeenCalledTimes(1)
  })

  it("keeps polling after a failed request", async () => {
    vi.spyOn(console, "warn").mockImplementation(() => {})
    fetch.mockRejectedValueOnce(new Error("network down"))
    await mount()

    await vi.advanceTimersByTimeAsync(FAST_INTERVAL_MS * 2)
    expect(fetch).toHaveBeenCalledTimes(2)
  })

  it("stops polling when the page goes away", async () => {
    await mount()
    await vi.advanceTimersByTimeAsync(FAST_INTERVAL_MS)
    expect(fetch).toHaveBeenCalledTimes(1)

    document.body.innerHTML = ""
    await vi.advanceTimersByTimeAsync(FAST_INTERVAL_MS * 5)
    expect(fetch).toHaveBeenCalledTimes(1)
  })
})
