import { expect } from "chai"
import $ from "jquery"
import { RetentionPolicyRules } from "./retention_policy_rules"

describe("RetentionPolicyRules", () => {
  const selector = `x"><b id="marker">x</b>`

  beforeEach(() => {
    document.body.innerHTML = `<div id="rules"></div>`
  })

  afterEach(() => {
    document.body.innerHTML = ""
  })

  for (const readOnly of [false, true]) {
    it(`renders a stored selector as the input value, readOnly=${readOnly}`, () => {
      new RetentionPolicyRules(
        "project",
        $("#rules"),
        [{ selector: selector, age: 86400 }],
        readOnly
      )

      expect(document.getElementById("marker")).to.equal(null)

      const inputs = document.querySelectorAll("#rules input[type=text]")
      expect(inputs.length).to.equal(1)
      expect(inputs[0].value).to.equal(selector)
    })
  }
})
