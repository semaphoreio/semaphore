import { expect } from "chai"
import { AgentPoller } from "./poller"

describe("AgentPoller", () => {
  const value = `x"><b id="marker">x</b>`
  const agent = (version) => ({
    name: value, version, os: value, ip_address: value, pid: 1, connected_at: { seconds: 0 }, disabled: false
  })

  afterEach(() => {
    document.body.innerHTML = ""
  })

  it("shows the agent's details as text", () => {
    const poller = new AgentPoller("/agents", "s1-test", null, "v2.0.0", "true")
    document.body.innerHTML = poller.renderAgent(agent("v2.0.0"))

    expect(document.getElementById("marker")).to.equal(null)
    expect(document.querySelector("h3").textContent).to.include(value)
    expect(document.body.textContent).to.include(`${value} · ${value} · PID: 1`)
    expect(document.querySelector("a").getAttribute("href")).to.equal(`/self_hosted_agents/s1-test/confirm_disable/${value}`)
  })

  it("shows the version with a warning when a newer one is available", () => {
    const poller = new AgentPoller("/agents", "s1-test", null, "v2.0.0", "true")

    expect(poller.agentVersion("v2.0.0")).to.equal("v2.0.0")
    expect(poller.agentVersion("v1.0.0")).to.include("⚠️ v1.0.0</span>")
  })
})
