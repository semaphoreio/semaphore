import yaml from "js-yaml"

import { expect } from "chai"
import { Workflow } from "./workflow"
import { Job } from "./job"
import { Agent } from "./agent"
import schemaValidator from "./pipeline_schema_validator"

describe("Job", () => {

  Agent.setupTestAgentTypes();

  describe("constructor", () => {
    describe("when the name is not set", () => {
      it("sets the name to Nameless <index>", () => {
        let wf = new Workflow({yamls: [
          yaml.safeDump({
            "version": "1.0",
            "blocks": [{
              "name": "A",
              "task": {
                "jobs": [
                  {
                    "commands": ["echo A"]
                  }
                ]
              }
            }]
          })
        ]})

        let job = wf.pipelines[0].blocks[0].jobs[0]

        expect(job.name).to.equal("Nameless 1")
      })
    })

    describe("parallelism", () => {
      let block = { afterUpdate: () => {} }

      describe("when it is not set", () => {
        it("sets the value to null", () => {
          let job = new Job(block, 0, {
            name: "A"
          })

          expect(job.parallelism).to.equal(null)
        })
      })

      describe("when it is set", () => {
        it("parses and stores the value", () => {
          let job = new Job(block, 0, {
            name: "A",
            parallelism: 10
          })

          expect(job.parallelism).to.equal(10)
        })
      })
    })

    describe("matrix", () => {
      let block = { afterUpdate: () => {} }

      describe("when it is not set", () => {
        it("sets the value to null", () => {
          let job = new Job(block, 0, {
            name: "A"
          })

          expect(job.matrix).to.equal(null)
        })
      })

      describe("when it is set", () => {
        it("parses and stores the value", () => {
          let job = new Job(block, 0, {
            name: "A",
            matrix: [
              {env_var: "A", values: ["1", "2"]},
              {env_var: "B", values: ["3", "4"]}
            ]
          })

          expect(job.matrix).to.deep.equal([
            {env_var: "A", values: ["1", "2"]},
            {env_var: "B", values: ["3", "4"]}
          ])
        })
      })
    })
  })

  describe("validate", () => {
    let block = { afterUpdate: () => {} }

    describe("when parallelism is a negative number", () => {
      it("adds an error", () => {
        let job = new Job(block, 0, {
          name: "A",
          parallelism: 10
        })

        job.changeParallelism(-10)
        job.validate()

        expect(job.errors.list("parallelism")).to.deep.equal([
          "Parallelism must be larger than 0"
        ])
      })
    })
  })

  describe("toJson", () => {
    let block = { afterUpdate: () => {} }

    describe("commands", () => {
      describe("when the job uses inline commands", () => {
        it("outputs the commands", () => {
          let job = new Job(block, 0, {name: "A", commands: ["echo A"]})

          expect(job.toJson()).to.deep.equal({name: "A", commands: ["echo A"]})
        })

        it("outputs edited commands", () => {
          let job = new Job(block, 0, {name: "A", commands: ["echo A"]})

          job.changeCommands(["echo B"])

          expect(job.toJson()).to.deep.equal({name: "A", commands: ["echo B"]})
        })
      })

      describe("when the job has neither commands nor commands_file", () => {
        it("outputs an empty commands list", () => {
          let job = new Job(block, 0, {name: "A"})

          expect(job.toJson()).to.deep.equal({name: "A", commands: []})
        })
      })

      describe("when the job uses commands_file", () => {
        it("keeps commands_file and does not add a commands key", () => {
          let job = new Job(block, 0, {name: "A", commands_file: "cmds.txt"})

          expect(job.toJson()).to.deep.equal({name: "A", commands_file: "cmds.txt"})
        })

        it("keeps commands_file when other fields are edited", () => {
          let job = new Job(block, 0, {name: "A", commands_file: "cmds.txt"})

          job.changeName("B")
          job.changeParallelism(2)

          expect(job.toJson()).to.deep.equal({name: "B", commands_file: "cmds.txt", parallelism: 2})
        })

        it("keeps commands_file when the commands box is cleared", () => {
          let job = new Job(block, 0, {name: "A", commands_file: "cmds.txt"})

          job.changeCommands([])

          expect(job.toJson()).to.deep.equal({name: "A", commands_file: "cmds.txt"})
        })

        it("replaces commands_file with inline commands typed by the user", () => {
          let job = new Job(block, 0, {name: "A", commands_file: "cmds.txt"})

          job.changeCommands(["echo A"])

          expect(job.toJson()).to.deep.equal({name: "A", commands: ["echo A"]})
        })
      })

      describe("when the job has both commands and commands_file", () => {
        it("keeps the inline commands and drops commands_file", () => {
          let job = new Job(block, 0, {name: "A", commands: ["echo A"], commands_file: "cmds.txt"})

          expect(job.toJson()).to.deep.equal({name: "A", commands: ["echo A"]})
        })
      })
    })

    describe("when a commands_file pipeline is loaded and re-serialized", () => {
      it("produces a valid pipeline without an empty commands key", () => {
        let wf = new Workflow({yamls: [
          yaml.safeDump({
            "version": "v1.0",
            "name": "P",
            "agent": {"machine": {"type": "e1-standard-2", "os_image": "ubuntu2004"}},
            "blocks": [{
              "name": "A",
              "task": {"jobs": [{"name": "J", "commands_file": "cmds.txt"}]}
            }]
          })
        ]})

        let pipeline = wf.pipelines[0]
        let job = pipeline.blocks[0].jobs[0]

        expect(job.toJson()).to.deep.equal({name: "J", commands_file: "cmds.txt"})

        let out = yaml.safeLoad(pipeline.toYaml())
        expect(out.blocks[0].task.jobs[0]).to.deep.equal({name: "J", commands_file: "cmds.txt"})
        expect(schemaValidator(out), JSON.stringify(schemaValidator.errors)).to.equal(true)
      })
    })

    describe("parallelism", () => {
      describe("when the initial structure had parallelism, but it was removed while editing", () => {
        it("removes the parallelism keyword from output", () => {
          let job = new Job(block, 0, {
            name: "A",
            parallelism: 10
          })

          job.disableParallelism()

          expect(job.toJson()).to.deep.equal({
            name: "A",
            commands: []
          })
        })
      })
    })

    describe("matrix", () => {
      describe("when matrix is present", () => {
        it("outputs matrix in the json", () => {
          let job = new Job(block, 0, {name: "A"})

          job.changeMatrix({env_var: "A", values: ["1"]})

          expect(job.toJson()).to.deep.equal({
            name: "A",
            commands: [],
            matrix: {
              env_var: "A",
              values: ["1"]
            }
          })
        })
      })

      describe("when the initial structure had matrix, but it was removed while editing", () => {
        it("removes the matrix keyword from output", () => {
          let job = new Job(block, 0, {
            name: "A",
            matrix: [
              {env_var: "A", values: ["1", "2"]}
            ]
          })

          job.disableMatrix()

          expect(job.toJson()).to.deep.equal({
            name: "A",
            commands: []
          })
        })
      })
    })
  })

})
