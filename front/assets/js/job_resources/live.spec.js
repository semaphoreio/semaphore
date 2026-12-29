import { expect } from "chai";
import sinon from "sinon";
import { LiveModel, Poller } from "./live";

const ok = (body) => Promise.resolve({ ok: true, status: 200, json: () => Promise.resolve(body) });
const status = (code) => Promise.resolve({ ok: false, status: code, json: () => Promise.resolve({}) });

function fakePage({ focused = true, hidden = false } = {}) {
  const doc = new window.EventTarget();
  const win = new window.EventTarget();
  doc.hidden = hidden;
  doc.hasFocus = () => focused;
  return {
    doc,
    win,
    focus() { focused = true; win.dispatchEvent(new window.Event("focus")); },
    blur() { focused = false; win.dispatchEvent(new window.Event("blur")); },
  };
}

// let pending promise callbacks run under fake timers
const settle = async () => { for (let i = 0; i < 5; i++) await Promise.resolve(); };

describe("LiveModel", () => {
  it("builds series with per-second rates and tracks commands", () => {
    const m = LiveModel({ started_ms: 1000, entries: [
      { type: "meta", t: 1000, ncpu: 2, mem_total: 8 },
      { type: "cmd_started", t: 1000, ci: 1, text: "make" },
      { type: "s", t: 3000, ci: 1, cpu: 50, mem: 2, rx: 2000, tx: 0, dr: 0, dw: 0 },
    ] });
    m.ingest([{ type: "s", t: 5000, ci: 1, cpu: 70, mem: 3, rx: 4000, tx: 0, dr: 0, dw: 0 }]);
    const s = m.snapshot();

    expect(s.series.t).to.deep.equal([2, 4]);
    expect(s.series.rx[1]).to.equal(2000);
    expect(s.memTotal).to.equal(8);
    expect(s.current.text).to.equal("make");
    expect(s.latest.cpu).to.equal(70);
  });

  it("ignores repeated or older samples, so re-sent entries do not duplicate", () => {
    const e = [{ type: "s", t: 3000, ci: 1, cpu: 1, mem: 1 }, { type: "cmd_started", t: 1000, ci: 1, text: "a" }];
    const m = LiveModel({ entries: e });
    m.ingest(e);
    expect(m.snapshot().samples).to.equal(1);
    expect(m.snapshot().commands).to.have.length(1);
  });
});

describe("Poller", () => {
  let clock;
  beforeEach(() => { clock = sinon.useFakeTimers(); });
  afterEach(() => clock.restore());

  it("polls every 2 s while focused, passing the latest cursor, and appends entries", async () => {
    const page = fakePage();
    const fetch = sinon.stub();
    fetch.onCall(0).returns(ok({ mode: "delta", running: true, cursor: "c2", entries: [{ type: "s", t: 1 }] }));
    fetch.onCall(1).returns(ok({ mode: "delta", running: true, cursor: "c2", entries: [] }));
    const got = [];
    Poller({ jobId: "j1", cursor: "c1", fetchImpl: fetch, doc: page.doc, win: page.win, onEntries: (e) => got.push(...e) }).start();

    expect(fetch.called).to.equal(false);
    await clock.tickAsync(1999);
    expect(fetch.called).to.equal(false);
    await clock.tickAsync(1);
    expect(fetch.firstCall.args[0]).to.equal("/jobs/j1/resources/data.json?since=c1");
    await clock.tickAsync(1999);
    expect(fetch.callCount).to.equal(1);
    await clock.tickAsync(1);
    expect(fetch.secondCall.args[0]).to.equal("/jobs/j1/resources/data.json?since=c2");
    expect(got).to.have.length(1);
  });

  it("polls every 15 s without focus and reads at once when focus comes back", async () => {
    const page = fakePage({ focused: false });
    const fetch = sinon.stub().returns(ok({ mode: "delta", running: true, cursor: "c", entries: [] }));
    Poller({ jobId: "j1", cursor: "c", fetchImpl: fetch, doc: page.doc, win: page.win }).start();

    await clock.tickAsync(14000);
    expect(fetch.callCount).to.equal(0);
    await clock.tickAsync(1000);
    expect(fetch.callCount).to.equal(1);

    page.focus();
    await settle();
    expect(fetch.callCount).to.equal(2);
    await clock.tickAsync(2000);
    expect(fetch.callCount).to.equal(3);

    page.blur();
    await clock.tickAsync(14000);
    expect(fetch.callCount).to.equal(3);
    await clock.tickAsync(1000);
    expect(fetch.callCount).to.equal(4);
  });

  it("a hidden tab counts as unfocused", async () => {
    const page = fakePage({ focused: true, hidden: true });
    const fetch = sinon.stub().returns(ok({ mode: "delta", running: true, cursor: "c", entries: [] }));
    Poller({ jobId: "j1", cursor: "c", fetchImpl: fetch, doc: page.doc, win: page.win }).start();
    await clock.tickAsync(2000);
    expect(fetch.callCount).to.equal(0);
    await clock.tickAsync(13000);
    expect(fetch.callCount).to.equal(1);
  });

  it("stops and calls onDone once the job finished", async () => {
    const page = fakePage();
    const fetch = sinon.stub().returns(ok({ mode: "delta", running: false, cursor: "c", entries: [] }));
    const done = sinon.spy();
    const p = Poller({ jobId: "j1", cursor: "c", fetchImpl: fetch, doc: page.doc, win: page.win, onDone: done }).start();
    await clock.tickAsync(1000);
    await clock.tickAsync(5000);
    expect(done.calledOnce).to.equal(true);
    expect(p.stopped()).to.equal(true);
    expect(fetch.callCount).to.equal(1);
  });

  it("stop() ends polling", async () => {
    const page = fakePage();
    const fetch = sinon.stub().returns(ok({ mode: "delta", running: true, cursor: "c", entries: [] }));
    const p = Poller({ jobId: "j1", cursor: "c", fetchImpl: fetch, doc: page.doc, win: page.win }).start();
    p.stop();
    page.focus();
    await clock.tickAsync(30000);
    expect(fetch.callCount).to.equal(0);
  });

  it("backs off on errors 2, 4, 8, 10 s and resets after a success", async () => {
    const page = fakePage();
    const fetch = sinon.stub();
    for (let i = 0; i < 6; i++) fetch.onCall(i).returns(i === 2 ? Promise.reject(new Error("net")) : status(503));
    fetch.onCall(6).returns(ok({ mode: "delta", running: true, cursor: "c", entries: [] }));
    fetch.returns(ok({ mode: "delta", running: true, cursor: "c", entries: [] }));
    Poller({ jobId: "j1", cursor: "c", fetchImpl: fetch, doc: page.doc, win: page.win }).start();

    const at = [];
    let last = 0;
    for (let t = 0; t <= 60000 && at.length < 8; t += 250) {
      await clock.tickAsync(250);
      if (fetch.callCount > last) { last = fetch.callCount; at.push(Date.now()); }
    }
    const gaps = at.slice(1).map((x, i) => x - at[i]);
    expect(gaps.slice(0, 7)).to.deep.equal([2000, 4000, 8000, 10000, 10000, 10000, 2000]);
  });

  it("no cursor yet: asks without since and picks up the cursor from the first answer", async () => {
    const page = fakePage();
    const fetch = sinon.stub();
    fetch.onCall(0).returns(ok({ mode: "none", running: true }));
    fetch.onCall(1).returns(ok({ mode: "live", running: true, cursor: "c9", entries: [] }));
    fetch.returns(ok({ mode: "delta", running: true, cursor: "c9", entries: [] }));
    Poller({ jobId: "j1", fetchImpl: fetch, doc: page.doc, win: page.win }).start();
    await clock.tickAsync(6000);
    expect(fetch.getCall(0).args[0]).to.equal("/jobs/j1/resources/data.json");
    expect(fetch.getCall(1).args[0]).to.equal("/jobs/j1/resources/data.json");
    expect(fetch.getCall(2).args[0]).to.equal("/jobs/j1/resources/data.json?since=c9");
  });

  it("more: true reads the next page right away, then falls back to the normal cadence", async () => {
    const page = fakePage();
    const fetch = sinon.stub();
    fetch.onCall(0).returns(ok({ mode: "delta", running: true, cursor: "p1", more: true, entries: [{ type: "s", t: 1 }] }));
    fetch.onCall(1).returns(ok({ mode: "delta", running: true, cursor: "p2", more: true, entries: [{ type: "s", t: 2 }] }));
    fetch.onCall(2).returns(ok({ mode: "delta", running: true, cursor: "p3", more: false, entries: [{ type: "s", t: 3 }] }));
    fetch.returns(ok({ mode: "delta", running: true, cursor: "p3", more: false, entries: [] }));
    const got = [];
    Poller({ jobId: "j1", cursor: "p0", fetchImpl: fetch, doc: page.doc, win: page.win, onEntries: (e) => got.push(...e) }).start();

    await clock.tickAsync(2000);
    await clock.tickAsync(10);
    expect(fetch.callCount).to.equal(3);
    expect(fetch.getCall(1).args[0]).to.equal("/jobs/j1/resources/data.json?since=p1");
    expect(fetch.getCall(2).args[0]).to.equal("/jobs/j1/resources/data.json?since=p2");
    expect(got).to.have.length(3);

    await clock.tickAsync(1900);
    expect(fetch.callCount).to.equal(3);
    await clock.tickAsync(100);
    expect(fetch.callCount).to.equal(4);
  });

  it("more: true followed by a 503 backs off instead of reading on", async () => {
    const page = fakePage();
    const fetch = sinon.stub();
    fetch.onCall(0).returns(ok({ mode: "delta", running: true, cursor: "p1", more: true, entries: [] }));
    fetch.onCall(1).returns(status(503));
    fetch.returns(ok({ mode: "delta", running: true, cursor: "p2", more: false, entries: [] }));
    Poller({ jobId: "j1", cursor: "p0", fetchImpl: fetch, doc: page.doc, win: page.win }).start();

    await clock.tickAsync(2000);
    await clock.tickAsync(10);
    expect(fetch.callCount).to.equal(2);
    await clock.tickAsync(1900);
    expect(fetch.callCount).to.equal(2);
    await clock.tickAsync(100);
    expect(fetch.callCount).to.equal(3);
    expect(fetch.getCall(2).args[0]).to.equal("/jobs/j1/resources/data.json?since=p1");
  });

  // The front browser pipeline only accepts html (Accept: application/json is a 406), so the
  // poller must not send a JSON Accept header; fetch's default (*/*) is accepted.
  it("sends no Accept header of its own", async () => {
    const page = fakePage();
    const fetch = sinon.stub().returns(ok({ mode: "delta", running: true, cursor: "c", entries: [] }));
    Poller({ jobId: "j1", cursor: "c", fetchImpl: fetch, doc: page.doc, win: page.win }).start();
    await clock.tickAsync(2000);
    const opts = fetch.firstCall.args[1] || {};
    expect(opts.headers).to.equal(undefined);
    expect(opts.credentials).to.equal("same-origin");
  });

  it("starts at once when the first page said more is ready, otherwise waits for the interval", async () => {
    const page = fakePage();
    const fetch = sinon.stub().returns(ok({ mode: "delta", running: true, cursor: "p2", more: false, entries: [] }));
    Poller({ jobId: "j1", cursor: "p1", more: true, fetchImpl: fetch, doc: page.doc, win: page.win }).start();
    await clock.tickAsync(0);
    expect(fetch.callCount).to.equal(1);
    expect(fetch.firstCall.args[0]).to.equal("/jobs/j1/resources/data.json?since=p1");

    const fetch2 = sinon.stub().returns(ok({ mode: "delta", running: true, cursor: "p2", more: false, entries: [] }));
    Poller({ jobId: "j2", cursor: "p1", more: false, fetchImpl: fetch2, doc: page.doc, win: page.win }).start();
    await clock.tickAsync(1999);
    expect(fetch2.callCount).to.equal(0);
    await clock.tickAsync(1);
    expect(fetch2.callCount).to.equal(1);
  });
});
