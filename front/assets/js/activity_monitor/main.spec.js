import { expect } from "chai"
import { nextPollDelay } from "./main"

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
