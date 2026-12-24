import { expect } from "chai"
import { escapeHtml } from "../../../escape_html"
import { PipelineConfigTempate } from "./pipeline"

describe("PipelineConfigTempate", () => {
  describe("#executionTimeLimit", () => {
    for (const [kind, value] of [["number", 2], ["text", `x"><b id="marker">x</b>`]]) {
      it(`shows a ${kind} as the input value`, () => {
        global.escapeHtml = escapeHtml
        const executionTimeLimit = { getValue: () => value, getUnit: () => "hours" }
        document.body.innerHTML = PipelineConfigTempate.executionTimeLimit({ executionTimeLimit })

        expect(document.getElementById("marker")).to.equal(null)
        expect(document.getElementById("execution-time-limit").value).to.equal(String(value))
        document.body.innerHTML = ""
      })
    }
  })
})
