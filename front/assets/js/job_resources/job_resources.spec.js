import { expect } from "chai";
import sinon from "sinon";

import "./match_media.spec_helper";
import { JobResources } from "./job_resources";

const response = (body) => Promise.resolve({ ok: true, status: 200, json: () => Promise.resolve(body) });

describe("JobResources", () => {
  let clock, fetch, root;
  const waiting = { mode: "none", running: true, job_id: "job-1" };

  beforeEach(() => {
    clock = sinon.useFakeTimers();
    sinon.stub(document, "hasFocus").returns(true);
    Object.defineProperty(document, "hidden", { configurable: true, get: () => false });
    fetch = sinon.stub().returns(response({ mode: "delta", running: true, cursor: "c1", entries: [] }));
    window.fetch = fetch;
    document.body.innerHTML = '<div id="job-resources"></div>';
    root = document.getElementById("job-resources");
  });

  afterEach(() => {
    JobResources.stop();
    clock.restore();
    sinon.restore();
    delete document.hidden;
    document.body.innerHTML = "";
  });

  it("a running job keeps polling while the page is up", async () => {
    JobResources.init(root, waiting);
    await clock.tickAsync(6000);
    expect(fetch.callCount).to.equal(3);
    expect(fetch.firstCall.args[0]).to.equal("/jobs/job-1/resources/data.json");
  });

  it("stop(), as on a Turbo navigation, ends polling and removes the pagehide listener", async () => {
    const add = sinon.spy(window, "addEventListener");
    const remove = sinon.spy(window, "removeEventListener");
    JobResources.init(root, waiting);
    await clock.tickAsync(2000);
    expect(fetch.callCount).to.equal(1);

    JobResources.stop();
    await clock.tickAsync(60000);
    expect(fetch.callCount).to.equal(1);
    const added = add.getCalls().filter((c) => c.args[0] === "pagehide");
    expect(added).to.have.length(1);
    expect(remove.getCalls().some((c) => c.args[0] === "pagehide" && c.args[1] === added[0].args[1])).to.equal(true);
  });

  it("init() again, as on the next Turbo visit, leaves one poller", async () => {
    JobResources.init(root, waiting);
    JobResources.init(root, { ...waiting, job_id: "job-2" });
    await clock.tickAsync(2000);
    expect(fetch.callCount).to.equal(1);
    expect(fetch.firstCall.args[0]).to.equal("/jobs/job-2/resources/data.json");
  });
});
