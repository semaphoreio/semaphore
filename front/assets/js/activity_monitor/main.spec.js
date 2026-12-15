import { expect } from "chai"
import { ActivityMonitor, nextPollDelay } from "./main"

describe("ActivityMonitor nextPollDelay", () => {
  it("starts polls 5 s apart when the response is fast", () => {
    expect(nextPollDelay(0)).to.equal(5000)
    expect(nextPollDelay(1000)).to.equal(4000)
    expect(nextPollDelay(2000)).to.equal(3000)
  })

  it("waits 3 s after a slow response, as before", () => {
    expect(nextPollDelay(2500)).to.equal(3000)
    expect(nextPollDelay(10000)).to.equal(3000)
  })
})

describe("ActivityMonitor poll", () => {
  const original = {}

  beforeEach(() => {
    original.fetch = global.fetch
    original.setTimeout = global.setTimeout
    original.now = performance.now
  })

  afterEach(() => {
    global.fetch = original.fetch
    global.setTimeout = original.setTimeout
    performance.now = original.now
  })

  it("measures the response time with performance.now", async () => {
    const clock = [100000, 101500]
    performance.now = () => clock.shift()
    global.fetch = () => Promise.resolve({ json: () => Promise.resolve({}) })

    const scheduled = new Promise((resolve) => {
      global.setTimeout = (_fn, delay) => resolve(delay)
    })

    const monitor = { refreshDataURL: "/activity/data", update: () => {} }
    ActivityMonitor.prototype.poll.call(monitor)

    expect(await scheduled).to.equal(3500)
  })
})
