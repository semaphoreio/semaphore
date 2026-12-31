import { expect } from "chai"
import { escapeHtml } from "../../../escape_html"
import { PromotionParametersTemplate } from "./promotion_params"

describe("PromotionParametersTemplate", () => {
  describe("#options", () => {
    it("shows the options exactly as written", () => {
      global.escapeHtml = escapeHtml
      const options = [`a & b`, `&lt;`, `x</textarea><b id="marker">x</b>`]
      document.body.innerHTML = PromotionParametersTemplate.options({ options }, 0)

      expect(document.getElementById("marker")).to.equal(null)
      expect(document.querySelector("textarea").value.split("\n")).to.deep.equal(options)
      document.body.innerHTML = ""
    })
  })
})
