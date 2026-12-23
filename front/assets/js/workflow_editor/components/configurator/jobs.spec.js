import { expect } from "chai"
import { escapeHtml } from "../../../escape_html"
import { Job } from "../../models/job"
import { JobsConfig } from "./jobs"

describe("JobsConfig", () => {
  const render = (parallelism) => {
    const job = new Job(null, 0, { name: "Job", commands: ["true"], parallelism })
    document.body.innerHTML = new JobsConfig({ on: () => {}, model: { jobs: [job] } }).render()
  }

  before(() => {
    global.escapeHtml = escapeHtml
  })

  afterEach(() => {
    document.body.innerHTML = ""
  })

  it("shows the number of parallel jobs", () => {
    render(4)

    expect(document.getElementById("parallelismInput").getAttribute("value")).to.equal("4")
    expect(document.querySelector("output").textContent).to.equal("4")
  })

  it("shows a parallelism that is not a number as text", () => {
    const value = `x"><b id="marker">x</b>`
    render(value)

    expect(document.getElementById("marker")).to.equal(null)
    expect(document.getElementById("parallelismInput").getAttribute("value")).to.equal(value)
    expect(document.querySelector("output").textContent).to.equal(value)
  })
})
