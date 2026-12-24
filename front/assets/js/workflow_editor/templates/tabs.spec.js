import { expect } from "chai"
import { TabsTemplate } from "./tabs"

describe("TabsTemplate", () => {
  for (const active of ["visual", "code"]) {
    it(`shows file names as text, active=${active}`, () => {
      const pipeline = { uid: "1", filePath: `.semaphore/x<b id="marker">x</b>.yml` }
      const editor = { workflow: { naturallySortedPipelines: () => [pipeline] } }
      document.body.innerHTML = TabsTemplate.render({ active, pipeline, editor })

      expect(document.getElementById("marker")).to.equal(null)
      expect(document.querySelector("[data-pipeline-uid]").textContent).to.include(`x<b id="marker">x</b>.yml`)
      document.body.innerHTML = ""
    })
  }
})
