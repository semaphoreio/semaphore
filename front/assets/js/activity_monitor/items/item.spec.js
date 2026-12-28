import { expect } from "chai"
import { Item } from "./item"

describe("Item", () => {

  describe(".jobSummary", () => {
    it("displays counts", () => {
      let item = {
        job_stats: {
          left: 3,
          running: {job_count: 10},
          waiting: {job_count: 2}
        }
      }

      expect(Item.jobSummary(item)).to.include("10 Jobs running")
      expect(Item.jobSummary(item)).to.include("+ 2 waiting")
      expect(Item.jobSummary(item)).to.include("+ 3 left")
    })

    describe("only running", () => {
      it("displays a runing badge", () => {
        let item = {
          job_stats: {
            running: {job_count: 10},
            waiting: {job_count: 0}
          }
        }

        expect(Item.jobSummary(item)).to.include("10 Jobs running")
        expect(Item.jobSummary(item)).to.not.include("waiting")
        expect(Item.jobSummary(item)).to.not.include("left")
      })
    })

    describe("only waiting", () => {
      it("displays a runing badge", () => {
        let item = {
          job_stats: {
            running: {job_count: 0},
            waiting: {job_count: 10}
          }
        }

        expect(Item.jobSummary(item)).to.include("10 Jobs waiting")
        expect(Item.jobSummary(item)).to.not.include("running")
        expect(Item.jobSummary(item)).to.not.include("left")
      })
    })

    describe("only left", () => {
      it("displays a runing badge", () => {
        let item = {
          job_stats: {
            left: 10,
            running: {job_count: 0},
            waiting: {job_count: 0}
          }
        }

        expect(Item.jobSummary(item)).to.include("10 Jobs left")
        expect(Item.jobSummary(item)).to.not.include("running")
        expect(Item.jobSummary(item)).to.not.include("waiting")
      })
    })
  })

  describe(".jobSummaryDescription", () => {
    describe("when only one agent type is used", () => {
      it("displays only one job type", () => {
        let item = {
          job_stats: {
            running: {machine_types: {"e1-standard-2": 2}},
            waiting: {machine_types: {"e1-standard-2": 1}}
          }
        }

        expect(Item.jobSummaryDescription(item)).to.equal("on e1-standard-2")
      })
    })

    describe("when agent types are mixed and every agent has waiting and running jobs", () => {
      it("displays a fuller description", () => {
        let item = {
          job_stats: {
            running: {machine_types: {"e1-standard-2": 1, "e1-standard-4": 2}},
            waiting: {machine_types: {"e1-standard-2": 1, "e1-standard-4": 1}}
          }
        }

        expect(Item.jobSummaryDescription(item)).to.equal("on e1-standard-2 (1 running, 1 waiting), e1-standard-4 (2 running, 1 waiting)")
      })
    })

    describe("when agent types are mixed and some agents have waiting and some only running jobs", () => {
      it("displays a fuller description", () => {
        let item = {
          job_stats: {
            running: {machine_types: {"e1-standard-2": 1, "e1-standard-4": 2}},
            waiting: {machine_types: {"e1-standard-2": 1, "e1-standard-8": 10}}
          }
        }

        expect(Item.jobSummaryDescription(item)).to.equal("on e1-standard-2 (1 running, 1 waiting), e1-standard-4 (2 running), e1-standard-8 (10 waiting)")
      })
    })

    describe("when no agents are used (transition states)", () => {
      it("displays nothing", () => {
        let item = {
          job_stats: {
            running: {machine_types: {}},
            waiting: {machine_types: {}}
          }
        }

        expect(Item.jobSummaryDescription(item)).to.equal("")
      })
    })
  })

  describe(".render", () => {
    const value = `x"><b id="marker">x</b>`
    const stats = {
      left: 0,
      running: {job_count: 1, machine_types: {[value]: 1}},
      waiting: {job_count: 1, machine_types: {[value]: 1, "e1-standard-2": 1}}
    }
    const base = {
      ref_type: "Branch", ref_name: value, ref_path: "/branches/1", project_name: value, project_path: "/projects/p",
      workflow_name: value, workflow_path: "/workflows/1", pipeline_name: value, pipeline_path: "/workflows/1",
      title: value, user_name: value, user_icon_path: value, debug_job_name: value, debug_job_path: "/jobs/1",
      job_stats: stats
    }
    const items = {
      "a pipeline": {...base, item_type: "Pipeline"},
      "a job debug session": {...base, item_type: "Debug Session", debug_type: "Job"},
      "a project debug session": {...base, item_type: "Debug Session", debug_type: "Project"}
    }

    afterEach(() => {
      document.body.innerHTML = ""
    })

    for (const [name, item] of Object.entries(items)) {
      it(`shows names of ${name} as text`, () => {
        document.body.innerHTML = Item.render(item, "active")

        expect(document.getElementById("marker")).to.equal(null)
        expect(document.body.textContent).to.include(`by ${value}`)
        expect(document.body.textContent).to.include(`${value} (1 running, 1 waiting)`)
        expect(document.querySelector("img.br-100").getAttribute("src")).to.equal(value)
      })
    }

    it("shows a single machine type as text", () => {
      const item = {...items["a pipeline"], job_stats: {running: stats.running, waiting: {}}}
      document.body.innerHTML = Item.render(item, "active")

      expect(document.getElementById("marker")).to.equal(null)
      expect(document.body.textContent).to.include(`on ${value}`)
    })
  })

})
