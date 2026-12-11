import { describe, it, expect, vi, beforeEach } from "vitest"
import loadScript from "load-script"
import {
  loadArgyleResource,
  loadPinwheelResource,
  loadProviderResources,
} from "@js/utilities/loadProviderResources.ts"

vi.mock("load-script")

describe("loadProviderResources", () => {
  beforeEach(() => {
    vi.clearAllMocks()
    global.Argyle = { name: "Argyle" }
    global.Pinwheel = { name: "Pinwheel" }
  })

  describe("loadArgyleResource", () => {
    it("loads the Argyle script", async () => {
      loadScript.mockImplementation((url, callback) => {
        callback(null, {})
      })

      const result = await loadArgyleResource()
      expect(loadScript).toHaveBeenCalledWith(
        "https://plugin.argyle.com/argyle.web.v5.js",
        expect.any(Function)
      )
      expect(result).toBe(global.Argyle)
    })
  })

  describe("loadPinwheelResource", () => {
    it("loads the Pinwheel script", async () => {
      loadScript.mockImplementation((url, callback) => {
        callback(null, {})
      })

      const result = await loadPinwheelResource()
      expect(loadScript).toHaveBeenCalledWith(
        "https://cdn.getpinwheel.com/pinwheel-v3.0.js",
        expect.any(Function)
      )
      expect(result).toBe(global.Pinwheel)
    })
  })

  describe("loadProviderResources", () => {
    it("loads only Argyle when only argyle is supported", async () => {
      loadScript.mockImplementation((url, callback) => {
        callback(null, {})
      })

      await loadProviderResources(["argyle"])

      expect(loadScript).toHaveBeenCalledTimes(1)
      expect(loadScript).toHaveBeenCalledWith(
        "https://plugin.argyle.com/argyle.web.v5.js",
        expect.any(Function)
      )
    })

    it("loads only Pinwheel when only pinwheel is supported", async () => {
      loadScript.mockImplementation((url, callback) => {
        callback(null, {})
      })

      await loadProviderResources(["pinwheel"])

      expect(loadScript).toHaveBeenCalledTimes(1)
      expect(loadScript).toHaveBeenCalledWith(
        "https://cdn.getpinwheel.com/pinwheel-v3.0.js",
        expect.any(Function)
      )
    })

    it("loads both when both are supported", async () => {
      loadScript.mockImplementation((url, callback) => {
        callback(null, {})
      })

      await loadProviderResources(["argyle", "pinwheel"])

      expect(loadScript).toHaveBeenCalledTimes(2)
    })

    it("loads nothing when none are supported", async () => {
      await loadProviderResources([])

      expect(loadScript).not.toHaveBeenCalled()
    })
  })
})
