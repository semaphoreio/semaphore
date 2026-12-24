import { expect } from "chai"
import { escapeHtml } from "../../../escape_html"
import { JobsConfig } from "./jobs"
import { PrologueConfig } from "./prologue"
import { EpilogueConfig } from "./epilogue"

describe("command fields in the configurator", () => {
  const commands = [
    `echo "a & b" > 'out.txt' < in.txt`,
    `echo "&lt; &amp;amp; &#39;"`,
    `cat </textarea><b id="marker">x</b>`
  ]
  const parent = {
    on: () => {},
    model: {
      jobs: [{
        name: "Job",
        commands,
        errors: { list: () => [] },
        hasParallelismEnabled: () => false,
        hasMatrixEnabled: () => false
      }],
      prologueCommands: () => commands,
      epilogueAlwaysCommands: () => commands,
      epilogueOnPassCommands: () => commands,
      epilogueOnFailCommands: () => commands
    }
  }

  before(() => {
    global.escapeHtml = escapeHtml
  })

  afterEach(() => {
    document.body.innerHTML = ""
  })

  for (const [Config, count] of [[JobsConfig, 1], [PrologueConfig, 1], [EpilogueConfig, 3]]) {
    it(`${Config.name} shows the commands exactly as written`, () => {
      const config = new Config(parent)
      document.body.innerHTML = config.render()

      const fields = [...document.querySelectorAll("textarea")]
      expect(fields.length).to.equal(count)
      fields.forEach((field) => expect(config.parseCommands(field.value)).to.deep.equal(commands))
      expect(document.getElementById("marker")).to.equal(null)
    })
  }
})
