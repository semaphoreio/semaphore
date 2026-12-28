import yaml from "js-yaml"
import _ from "lodash"
import { expect } from "chai"

import { Features } from "../../../features";
import { Promotion } from "../../models/promotion";
import { Workflow } from "../../models/workflow";
import { Agent } from "../../models/agent";
import { PromotionConfigTemplate } from "./promotion";
import { escapeHtml } from "../../../escape_html";

describe("PromotionConfigTemplate", () => {
  beforeEach(() => {
    global.escapeHtml = escapeHtml;
  })

  describe("#deploymentTargets", () => {
    describe("when target is configured", () => {
      it("renders it as selected", () => {
        Features.setFeature("deploymentTargets", true)
        Promotion.setValidDeploymentTargets(["Staging", "Production"])

        const promotion = { "name": "Prod", "deployment_target": "Production" }
        const workflow = testWorkflow([promotion])
        workflow.validate()

        const wfPromotion = workflow.pipelines[0].promotions[0]
        const renderedHtml = PromotionConfigTemplate.deploymentTargets(wfPromotion)

        expect(renderedHtml).not.to.contain("form-control-error")
        expect(renderedHtml).not.to.contain("<p class=\"f6 mb0 red\">")

        expect(renderedHtml).to.contain("<option value=\"\">No target</option>")
        expect(renderedHtml).to.contain("<option value=\"Production\" selected>Target: Production</option>")
        expect(renderedHtml).to.contain("<option value=\"Staging\">Target: Staging</option>")
      })
    })

    describe("when target is not configured", () => {
      it("renders no target as selected ", () => {
        Features.setFeature("deploymentTargets", true)
        Promotion.setValidDeploymentTargets(["Staging", "Production"])

        const promotion = { "name": "Prod" }
        const workflow = testWorkflow([promotion])
        workflow.validate()

        const wfPromotion = workflow.pipelines[0].promotions[0]
        const renderedHtml = PromotionConfigTemplate.deploymentTargets(wfPromotion)

        expect(renderedHtml).not.to.contain("form-control-error")
        expect(renderedHtml).not.to.contain("<p class=\"f6 mb0 red\">")

        expect(renderedHtml).to.contain("<option value=\"\" selected>No target</option>")
        expect(renderedHtml).to.contain("<option value=\"Production\">Target: Production</option>")
        expect(renderedHtml).to.contain("<option value=\"Staging\">Target: Staging</option>")
      })
    })

    describe("when target is configured badly", () => {
      it("invalid option is selected ", () => {
        Features.setFeature("deploymentTargets", true)
        Promotion.setValidDeploymentTargets(["Staging", "Production"])

        const promotion = { "name": "Prod", "deployment_target": "Canary" }
        const workflow = testWorkflow([promotion])
        workflow.validate()

        const wfPromotion = workflow.pipelines[0].promotions[0]
        const renderedHtml = PromotionConfigTemplate.deploymentTargets(wfPromotion)

        expect(renderedHtml).to.contain("form-control-error")
        expect(renderedHtml).to.contain("<p class=\"f6 mb0 red\">Deployment target &quot;Canary&quot; is not available for this project</p>")

        expect(renderedHtml).to.contain("<option value=\"Canary\" selected disabled>Target: Canary</option>")
        expect(renderedHtml).to.contain("<option value=\"\">No target</option>")
        expect(renderedHtml).to.contain("<option value=\"Production\">Target: Production</option>")
        expect(renderedHtml).to.contain("<option value=\"Staging\">Target: Staging</option>")
      })
    })

    describe("when target names have special characters", () => {
      for (const valid of [true, false]) {
        it(`shows them as text, available=${valid}`, () => {
          const target = `x"><b id="marker">x</b>`
          Promotion.setValidDeploymentTargets(valid ? [target, `${target}2`] : [`${target}2`])

          const workflow = testWorkflow([{ "name": "Prod", "deployment_target": target }])
          workflow.validate()
          document.body.innerHTML = PromotionConfigTemplate.deploymentTargets(workflow.pipelines[0].promotions[0])

          const select = document.getElementById("promotionDeploymentTarget")
          expect(document.getElementById("marker")).to.equal(null)
          expect(select.options[select.selectedIndex].value).to.equal(target)
          expect(select.options[select.selectedIndex].text).to.equal(`Target: ${target}`)
          expect(select.options[select.options.length - 1].value).to.equal(`${target}2`)
          expect(select.options[select.options.length - 1].text).to.equal(`Target: ${target}2`)
          expect(document.querySelectorAll("p.red").length).to.equal(valid ? 0 : 1)
          document.body.innerHTML = ""
        })
      }
    })
  })
})

function testWorkflow(promotions) {
  Agent.setupTestAgentTypes();

  return new Workflow({
    yamls: [
      yaml.safeDump({
        "version": "1.0",
        "blocks": [{ "name": "A" }],
        "promotions": promotions
      })
    ]
  })
}
