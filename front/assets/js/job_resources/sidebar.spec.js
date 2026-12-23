import { expect } from "chai";
import sinon from "sinon";

import "./match_media.spec_helper";
import { JobMetricsSidebar } from "./sidebar";

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

const summary = (running = false) => ({
  mode: "ok",
  job_id: "job-1",
  job_name: "build",
  detail_url: "/jobs/job-1/resources",
  summary: {
    job: { machine_type: "f1-standard-2", ncpu: 2, mem_total: 8e9, duration_s: 20, running, cpu_p95: 50, mem_max: 1e9, mem_ratio: 0.1, rx: 0, tx: 0, dr: 0, dw: 0, core_s: 10, idle_s: 0 },
    verdict: { action: "ok", reason: "fine", basis: "this run only" },
    history: { available: false },
    badge: null,
    commands: [{ idx: 1, text: "make test", start_s: 0, dur_ms: 20000, dominant: "cpu", cpu_avg: 50 }],
    top: [{ idx: 1, text: "make test", dur_ms: 20000, share_pct: 100, dominant: "cpu" }],
    regressions: [],
    downloads: [],
    spark: { t: [0, 2], cpu: [50, 50], mem: [1e9, 1e9] },
  },
});

const response = (body, ok = true) => Promise.resolve({ ok, json: () => Promise.resolve(body) });

function page({ enabled = true, jobs = ["job-1", "job-2"] } = {}) {
  document.body.innerHTML =
    (enabled ? '<div id="job-resource-metrics" class="dn" data-enabled="true"></div>' : "") +
    jobs.map((id) => `<a href="/jobs/${id}" data-job-resources-id="${id}"><div>${id} name</div><span>00:20</span></a>`).join("");
}

const icon = (id) => document.querySelector(`.jrm-job-icon[data-job-id="${id}"]`);
const body = () => document.querySelector(".jrm-side-body");

describe("JobMetricsSidebar", () => {
  let fetch;

  beforeEach(() => {
    JobMetricsSidebar.reset();
    fetch = sinon.stub();
    window.fetch = fetch;
  });

  afterEach(() => {
    sinon.restore();
    document.body.innerHTML = "";
  });

  it("with the feature off: no icons, no side bar, no requests", async () => {
    page({ enabled: false });
    JobMetricsSidebar.init();
    await flush();

    expect(document.querySelectorAll(".jrm-job-icon")).to.have.length(0);
    expect(document.querySelector(".jrm-side")).to.equal(null);
    expect(fetch.called).to.equal(false);
  });

  it("with the feature on: only an icon per job, no metrics and no requests before a click", async () => {
    page();
    JobMetricsSidebar.init();
    await flush();

    expect(document.querySelectorAll(".jrm-job-icon")).to.have.length(2);
    expect(document.querySelectorAll(".jrm-badge, .jrm-side svg")).to.have.length(0);
    expect(document.querySelector(".jrm-side")).to.equal(null);
    icon("job-1").dispatchEvent(new window.MouseEvent("mouseover", { bubbles: true }));
    await flush();
    expect(fetch.called).to.equal(false);
  });

  it("click: side bar opens at once in a loading state, then exactly one request for that job", async () => {
    let resolve;
    fetch.returns(new Promise((r) => (resolve = r)));
    page();
    JobMetricsSidebar.init();

    icon("job-1").click();

    expect(document.querySelector(".jrm-side").classList.contains("open")).to.equal(true);
    expect(body().dataset.state).to.equal("loading");
    expect(fetch.callCount).to.equal(1);
    expect(fetch.firstCall.args[0]).to.equal("/jobs/job-1/resources/summary.json");
    expect((fetch.firstCall.args[1] || {}).headers).to.equal(undefined);

    resolve({ ok: true, json: () => Promise.resolve(summary()) });
    await flush();
    await flush();

    expect(body().dataset.state).to.equal("ok");
    expect(body().textContent).to.contain("make test");
    expect(fetch.callCount).to.equal(1);
  });

  it("re-opening a finished job uses the cached result", async () => {
    fetch.returns(response(summary(false)));
    page();
    JobMetricsSidebar.init();

    icon("job-1").click();
    await flush();
    await flush();
    icon("job-1").click();
    await flush();
    await flush();

    expect(fetch.callCount).to.equal(1);
    expect(body().dataset.state).to.equal("ok");
  });

  it("re-opening a running job fetches again", async () => {
    fetch.returns(response(summary(true)));
    page();
    JobMetricsSidebar.init();

    icon("job-1").click();
    await flush();
    await flush();
    icon("job-1").click();
    await flush();
    await flush();

    expect(fetch.callCount).to.equal(2);
  });

  it("no data: the side bar says so", async () => {
    fetch.returns(response({ mode: "none", job_id: "job-1" }));
    page();
    JobMetricsSidebar.init();

    icon("job-1").click();
    await flush();
    await flush();

    expect(body().dataset.state).to.equal("none");
  });

  it("service error or network failure: unavailable state, retried on the next open", async () => {
    fetch.onFirstCall().returns(response({}, false));
    fetch.onSecondCall().returns(Promise.reject(new Error("offline")));
    page();
    JobMetricsSidebar.init();

    icon("job-1").click();
    await flush();
    await flush();
    expect(body().dataset.state).to.equal("unavailable");

    icon("job-1").click();
    await flush();
    await flush();
    expect(body().dataset.state).to.equal("unavailable");
    expect(fetch.callCount).to.equal(2);
  });

  it("a late response for another job does not replace the open one", async () => {
    let resolveFirst;
    fetch.onFirstCall().returns(new Promise((r) => (resolveFirst = r)));
    fetch.onSecondCall().returns(response({ mode: "none", job_id: "job-2" }));
    page();
    JobMetricsSidebar.init();

    icon("job-1").click();
    icon("job-2").click();
    await flush();
    await flush();
    resolveFirst({ ok: true, json: () => Promise.resolve(summary()) });
    await flush();
    await flush();

    expect(body().dataset.state).to.equal("none");
  });

  it("job boxes added later are decorated, until stop()", async () => {
    page();
    JobMetricsSidebar.init();
    document.body.insertAdjacentHTML("beforeend", '<a href="/jobs/job-3" data-job-resources-id="job-3"><div>job-3 name</div></a>');
    await flush();
    expect(icon("job-3")).to.not.equal(null);

    JobMetricsSidebar.stop();
    document.body.insertAdjacentHTML("beforeend", '<a href="/jobs/job-4" data-job-resources-id="job-4"><div>job-4 name</div></a>');
    await flush();
    expect(icon("job-4")).to.equal(null);
  });

  it("Escape closes the side bar; stop() removes the side bar and the same document listener init() added", async () => {
    const add = sinon.spy(document, "addEventListener");
    const remove = sinon.spy(document, "removeEventListener");
    fetch.returns(response(summary(false)));
    page();
    JobMetricsSidebar.init();
    icon("job-1").click();
    await flush();
    expect(document.querySelector(".jrm-side").classList.contains("open")).to.equal(true);
    document.dispatchEvent(new window.KeyboardEvent("keydown", { key: "Escape" }));
    expect(document.querySelector(".jrm-side").classList.contains("open")).to.equal(false);

    JobMetricsSidebar.stop();
    expect(document.querySelector(".jrm-side")).to.equal(null);
    const added = add.getCalls().filter((c) => c.args[0] === "keydown");
    expect(added).to.have.length(1);
    expect(remove.getCalls().some((c) => c.args[0] === "keydown" && c.args[1] === added[0].args[1])).to.equal(true);
  });

  it("init() again, as on the next Turbo visit, keeps one document listener", () => {
    page();
    JobMetricsSidebar.init();
    const add = sinon.spy(document, "addEventListener");
    const remove = sinon.spy(document, "removeEventListener");
    JobMetricsSidebar.init();
    const added = add.getCalls().filter((c) => c.args[0] === "keydown");
    expect(added).to.have.length(1);
    expect(remove.getCalls().some((c) => c.args[0] === "keydown" && c.args[1] === added[0].args[1])).to.equal(true);
  });

  describe("running job", () => {
    let clock;
    beforeEach(() => {
      clock = sinon.useFakeTimers();
      sinon.stub(document, "hasFocus").returns(true);
      // jsdom reports a hidden document; this page is visible and focused
      Object.defineProperty(document, "hidden", { configurable: true, get: () => false });
    });
    afterEach(() => {
      clock.restore();
      delete document.hidden;
    });

    const live = {
      mode: "live", running: true, cursor: "c1", job_id: "job-1", job_name: "build", detail_url: "/jobs/job-1/resources",
      job: { started_ms: 1000 },
      entries: [{ type: "cmd_started", t: 1000, ci: 1, text: "make" }, { type: "s", t: 3000, ci: 1, cpu: 40, mem: 1, rx: 0, tx: 0, dr: 0, dw: 0 }],
    };

    it("shows a live panel after the click and polls with the cursor until closed", async () => {
      fetch.onFirstCall().returns(response(live));
      fetch.returns(response({ mode: "delta", running: true, cursor: "c2", entries: [{ type: "s", t: 5000, ci: 1, cpu: 60, mem: 1 }] }));
      page();
      JobMetricsSidebar.init();
      await clock.tickAsync(5000);
      expect(fetch.called).to.equal(false);

      icon("job-1").click();
      await clock.tickAsync(0);
      expect(body().dataset.state).to.equal("live");
      expect(fetch.callCount).to.equal(1);

      await clock.tickAsync(1999);
      expect(fetch.callCount).to.equal(1);
      await clock.tickAsync(1);
      expect(fetch.callCount).to.equal(2);
      expect(fetch.secondCall.args[0]).to.equal("/jobs/job-1/resources/data.json?since=c1");
      await clock.tickAsync(2000);
      expect(fetch.thirdCall.args[0]).to.equal("/jobs/job-1/resources/data.json?since=c2");

      document.querySelector(".jrm-close").click();
      const n = fetch.callCount;
      await clock.tickAsync(20000);
      expect(fetch.callCount).to.equal(n);
    });

    it("stop(), as on a Turbo navigation, ends polling for an open running job", async () => {
      fetch.onFirstCall().returns(response(live));
      fetch.returns(response({ mode: "delta", running: true, cursor: "c2", entries: [] }));
      page();
      JobMetricsSidebar.init();
      icon("job-1").click();
      await clock.tickAsync(2000);
      expect(fetch.callCount).to.equal(2);

      JobMetricsSidebar.stop();
      await clock.tickAsync(60000);
      expect(fetch.callCount).to.equal(2);
    });

    it("loads the finished summary once the job is done", async () => {
      fetch.onCall(0).returns(response(live));
      fetch.onCall(1).returns(response({ mode: "delta", running: false, cursor: "c1", entries: [] }));
      fetch.onCall(2).returns(response(summary(false)));
      page();
      JobMetricsSidebar.init();

      icon("job-1").click();
      await clock.tickAsync(0);
      await clock.tickAsync(2000);
      await clock.tickAsync(10);

      expect(fetch.thirdCall.args[0]).to.equal("/jobs/job-1/resources/summary.json");
      expect(body().dataset.state).to.equal("ok");
      await clock.tickAsync(10000);
      expect(fetch.callCount).to.equal(3);
    });
  });
});
