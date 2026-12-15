import { expect } from "chai"
import $ from "jquery"
import sinon from "sinon"
import { JobLogs } from "./logs"
import { Highlight } from "./highlight"
import { State } from "./state"
import { Events } from "./events"
import { EventsFetcher } from "./events_fetcher"
import { Render } from "./render"
import { SleepDetector } from "../sleep_detector"

global.fetch = require("node-fetch")

//
// Turbo keeps window and document alive across visits, so everything the job
// log page starts has to be stoppable. These cover the contract JobLogs.stop
// depends on, one module at a time.
//
describe("job log teardown", () => {
  describe("Events.reset", () => {
    it("clears items left over from the previous job", () => {
      Events.addItems([{ event: "one" }, { event: "two" }])

      Events.reset()

      expect(Events.size()).to.equal(0)
    })

    it("marks the stream running again after a finished job stopped it", () => {
      Events.stop()
      expect(Events.isRunning()).to.equal(false)

      Events.reset()

      expect(Events.isRunning()).to.equal(true)
    })
  })

  describe("EventsFetcher.stop", () => {
    const options = { url: "/events", maxConsecutiveErrors: 5, backOffInterval: 5000, regularInterval: 200 }
    let fetch

    beforeEach(() => {
      Events.reset()
      EventsFetcher.init(options)
      fetch = sinon.stub(global, "fetch")
    })

    afterEach(() => {
      EventsFetcher.stop()
      Events.reset()
      fetch.restore()
    })

    it("ignores scheduled ticks from the previous job", async () => {
      const gen = EventsFetcher.gen
      EventsFetcher.stop()
      await EventsFetcher.tick()
      EventsFetcher.init(options)
      EventsFetcher.scheduleTick(0, gen)
      await EventsFetcher.tick(gen)

      expect(fetch.called).to.equal(false)
      expect(EventsFetcher.timeout).to.equal(null)
    })

    it("aborts the old request and skips its response after restarting", async () => {
      const json = sinon.spy()
      fetch.resolves({ status: 200, json })
      const pending = EventsFetcher.tick()
      const { signal } = fetch.firstCall.args[1]

      EventsFetcher.init(options)
      await pending

      expect(signal.aborted).to.equal(true)
      expect(json.called).to.equal(false)
      expect(EventsFetcher.timeout).to.equal(null)
    })

    it("discards a body decoded after the next job starts polling", async () => {
      const json = sinon.stub().resolves({ events: [{ event: "old" }], next: 42 })
      fetch.onFirstCall().resolves({ status: 200, json })
      fetch.onSecondCall().resolves({
        status: 200, json: async () => ({ events: [{ event: "new" }], next: 1 })
      })
      const pending = EventsFetcher.tick()
      await Promise.resolve()
      expect(json.calledOnce).to.equal(true)

      EventsFetcher.init(options)
      await pending
      expect(EventsFetcher.timeout).to.equal(null)
      expect(EventsFetcher.next).to.equal(0)

      await EventsFetcher.tick()
      expect(Events.getAllItems()).to.deep.equal([{ event: "new" }])
      expect(EventsFetcher.next).to.equal(1)
      expect(EventsFetcher.timeout).to.not.equal(null)
    })

    it("does not count or retry errors from the previous job", async () => {
      fetch.rejects(new Error("request aborted"))
      const pending = EventsFetcher.tick()
      EventsFetcher.init(options)
      await pending

      expect(EventsFetcher.consecutiveErrorsCounter).to.equal(0)
      expect(EventsFetcher.timeout).to.equal(null)
      expect(State.get("fetching")).to.equal("in_progress")
    })
  })

  describe("JobLogs.stop", () => {
    afterEach(() => {
      JobLogs.stop()
      sinon.restore()
    })

    it("ignores a successful artifact check from the previous job", async () => {
      sinon.stub(global, "fetch").resolves({ ok: true })
      const pending = JobLogs.prototype.start.call({ config: { artifactLogsURL: "/artifact" } })
      JobLogs.stop()
      State.init({ fetching: "ready" })
      await pending

      expect(State.get("trimmed_logs")).to.equal(undefined)
    })

    it("does not fall back to streaming when a previous artifact check fails", async () => {
      const fetch = sinon.stub(global, "fetch").rejects(new Error("request aborted"))
      const startLogs = sinon.spy()
      State.init({ fetching: "ready" })
      const pending = JobLogs.prototype.start.call({ config: { artifactLogsURL: "/artifact" }, startLogs })

      JobLogs.stop()
      await pending

      expect(fetch.firstCall.args[1].signal.aborted).to.equal(true)
      expect(startLogs.called).to.equal(false)
    })

    it("cancels pending layout work and removes only the job resize handler", () => {
      const clock = sinon.useFakeTimers()
      const other = sinon.spy()
      const panel = $('<div id="job-log-container"></div>').appendTo(document.body)
      $(window).on("resize.other", other)
      try {
        sinon.stub(Highlight, "init")
        sinon.stub(JobLogs.prototype, "on")
        new JobLogs({ isJobFinished: true, logState: {} })
        clock.tick(50)
        expect(panel.height()).to.equal(800)
        panel.height(0)
        $(window).trigger("resize")
        JobLogs.stop()
        $(window).trigger("resize")
        clock.tick(50)

        expect(other.callCount).to.equal(2)
        expect(panel.height()).to.equal(0)
      } finally {
        $(window).off("resize.other", other)
        panel.remove()
      }
    })
  })

  describe("Render.start", () => {
    it("clears restored commands before replaying events", () => {
      const log = $('<div id="job-log"><div class="job-log-fold"></div></div>').appendTo(document.body)
      try {
        Events.reset()
        Render.start({ div: "#job-log", isJobFinished: true })
        expect(log.children().length).to.equal(0)
      } finally {
        Render.stop()
        log.remove()
      }
    })
  })

  describe("Render.stop", () => {
    it("stops the render loop rescheduling itself", () => {
      Render.init({ div: "#job-log", isJobFinished: true })
      Render.stop()

      Render.tick()

      expect(Render.timeout).to.equal(null)
    })
  })

  describe("SleepDetector.stop", () => {
    it("clears the interval", () => {
      SleepDetector.init(() => {})
      expect(SleepDetector.ticker).to.not.equal(null)

      SleepDetector.stop()

      expect(SleepDetector.ticker).to.equal(null)
    })

    it("does not stack an interval when a second page initialises", () => {
      SleepDetector.init(() => {})
      const first = SleepDetector.ticker

      SleepDetector.init(() => {})

      expect(SleepDetector.ticker).to.not.equal(first)
      SleepDetector.stop()
    })
  })
})
