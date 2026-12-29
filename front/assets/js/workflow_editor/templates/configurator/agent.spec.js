import { expect } from "chai"
import { escapeHtml } from "../../../escape_html"
import { Agent } from "../../models/agent"
import { AgentConfig } from "./agent"

describe("AgentConfig", () => {
  const value = `x"><b id="marker">x</b>`
  const render = (structure) => {
    document.body.innerHTML = AgentConfig.render(new Agent({}, structure))
    expect(document.getElementById("marker")).to.equal(null)
  }

  beforeEach(() => {
    global.escapeHtml = escapeHtml
    Agent.setupTestAgentTypes()
  })

  afterEach(() => {
    document.body.innerHTML = ""
  })

  it("shows container names and images as input values", () => {
    render({
      machine: { type: "e1-standard-2" },
      containers: [{ name: value, image: value }, { name: value, image: value }]
    })

    const inputs = document.querySelectorAll("[data-action=changeContainerName], [data-action=changeContainerImage]")
    expect([...inputs].map((input) => input.value)).to.deep.equal([value, value, value, value])
  })

  it("shows an unavailable OS image as text", () => {
    render({ machine: { type: "e1-standard-2", os_image: value } })

    expect(document.body.textContent).to.include(`The image ${value} is not available`)
  })

  it("shows an unavailable machine type as text", () => {
    render({ machine: { type: value } })

    expect(document.body.textContent).to.include(`The machine type ${value} is not available`)
  })

  it("shows an unavailable machine type of a container agent as text", () => {
    render({ machine: { type: value }, containers: [{ name: "main", image: "ruby" }] })

    expect(document.body.textContent).to.include(`The ${value} agent type is not available`)
  })

  it("shows the available OS images as options", () => {
    render({ machine: { type: "e1-standard-2", os_image: "ubuntu2204" } })

    const select = document.querySelector("[name=osImage]")
    expect(select.value).to.equal("ubuntu2204")
    expect(select.selectedOptions[0].text).to.equal("ubuntu2204")
  })
})
