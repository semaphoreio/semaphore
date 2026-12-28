import { expect } from "chai"
import { PipelineTemplate } from "./pipeline"

describe("PipelineTemplate", () => {
  describe("#renderYAMLError", () => {
    it("shows the error message as text", () => {
      const reason = `unidentified alias "x<b id="marker">x</b>"`
      document.body.innerHTML = PipelineTemplate.renderYAMLError({ yamlError: { reason, mark: { line: 1, column: 2 } } })

      expect(document.getElementById("marker")).to.equal(null)
      expect(document.querySelector("code").textContent).to.equal(`error message: ${reason}`)
      document.body.innerHTML = ""
    })
  })
})
