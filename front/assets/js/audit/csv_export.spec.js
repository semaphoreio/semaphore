import { expect } from "chai";
import {
  AuditCsvExport,
  ExportAborted,
  PageError,
  blobSink,
  exportFilename,
  fetchPage,
  formatProgress,
  pageUrl,
  retryDelay,
  runExport,
} from "./csv_export";

const HEADER = "resource,operation,timestamp\r\n";

const encoder = new TextEncoder();
const decoder = new TextDecoder();

// A fake /audit/csv/page: `total` rows served `perPage` at a time with
// "p<offset>" cursors, the CSV header only on the first page.
function fakeServer({ total, perPage, failures = {} }) {
  const calls = [];

  const handle = (cursor) => {
    calls.push(cursor);
    const attempt = calls.filter((c) => c === cursor).length;
    const failure = failures[cursor];

    if (failure && attempt <= failure.times) {
      return { status: failure.status };
    }

    const offset = cursor === "" ? 0 : parseInt(cursor.slice(1), 10);
    const last = Math.min(offset + perPage, total);
    let body = cursor === "" ? HEADER : "";

    for (let i = offset + 1; i <= last; i++) body += `Secret,Added,row-${i}\r\n`;

    return {
      status: 200,
      body,
      rows: last - offset,
      nextCursor: last < total ? `p${last}` : "",
    };
  };

  return { calls, handle };
}

function fakeResponse({ status, body = "", rows, nextCursor, headers }) {
  const allHeaders =
    headers ||
    (status === 200 ? { "x-audit-next-cursor": nextCursor, "x-audit-rows": String(rows) } : {});

  return {
    ok: status >= 200 && status < 300,
    status,
    headers: { get: (name) => (name in allHeaders ? allHeaders[name] : null) },
    text: async () => body,
    arrayBuffer: async () => encoder.encode(body).buffer,
  };
}

function fetchFor(server) {
  const urls = [];

  const fetchFn = async (url) => {
    urls.push(url);
    const cursor = new URL(url, "http://x").searchParams.get("cursor") || "";
    return fakeResponse(server.handle(cursor));
  };

  return { urls, fetchFn };
}

function memorySink() {
  const sink = { chunks: [], closed: false, aborted: false };
  sink.write = async (chunk) => sink.chunks.push(chunk);
  sink.close = async () => (sink.closed = true);
  sink.abort = async () => (sink.aborted = true);
  sink.text = () => sink.chunks.map((c) => decoder.decode(c)).join("");
  return sink;
}

const noSleep = async () => {};

function loaderFor(server) {
  const { fetchFn } = fetchFor(server);
  return (cursor, signal) => fetchPage(fetchFn, pageUrl("/audit/csv/page", { cursor }), signal);
}

function rowsIn(text) {
  return text.split("\r\n").filter((line) => line.startsWith("Secret"));
}

describe("audit CSV export", () => {
  describe("pageUrl", () => {
    it("omits empty params", () => {
      expect(pageUrl("/audit/csv/page", { from: "", to: "", cursor: "" })).to.equal(
        "/audit/csv/page"
      );
    });

    it("sends the range and the cursor, encoded", () => {
      expect(
        pageUrl("/audit/csv/page", { from: "2026-01-01", to: "2026-02-01", cursor: "g2=" })
      ).to.equal("/audit/csv/page?from=2026-01-01&to=2026-02-01&cursor=g2%3D");
    });
  });

  describe("exportFilename", () => {
    it("matches the one-shot export names", () => {
      expect(exportFilename({})).to.equal("audit.csv");
      expect(exportFilename({ from: "2026-01-01", to: "2026-01-31" })).to.equal(
        "audit_2026-01-01_2026-01-31.csv"
      );
      expect(exportFilename({ from: "2026-01-01" })).to.equal("audit_2026-01-01_now.csv");
      expect(exportFilename({ to: "2026-01-31" })).to.equal("audit_start_2026-01-31.csv");
    });
  });

  describe("fetchPage", () => {
    it("returns the body, the row count and the next cursor", async () => {
      const page = await fetchPage(
        async () => fakeResponse({ status: 200, body: "a,b\r\n", rows: 1, nextCursor: "p1" }),
        "/x"
      );

      expect(decoder.decode(page.body)).to.equal("a,b\r\n");
      expect(page.rows).to.equal(1);
      expect(page.nextCursor).to.equal("p1");
    });

    it("sends no Accept header (front's browser pipeline answers text/csv with 406)", async () => {
      let options;
      await fetchPage(async (_url, opts) => {
        options = opts;
        return fakeResponse({ status: 200, body: "", rows: 0, nextCursor: "" });
      }, "/x");

      expect(options.headers).to.equal(undefined);
      expect(options.credentials).to.equal("same-origin");
    });

    it("server errors and network errors are retryable", async () => {
      for (const status of [500, 502, 503, 504, 429, 408]) {
        const error = await fetchPage(async () => fakeResponse({ status }), "/x").catch((e) => e);
        expect(error).to.be.instanceOf(PageError);
        expect(error.retryable, `status ${status}`).to.equal(true);
      }

      const network = await fetchPage(async () => {
        throw new TypeError("Failed to fetch");
      }, "/x").catch((e) => e);
      expect(network.retryable).to.equal(true);
    });

    it("client errors are not retryable and keep the server message", async () => {
      const error = await fetchPage(
        async () => fakeResponse({ status: 400, body: "Invalid \"cursor\"" }),
        "/x"
      ).catch((e) => e);

      expect(error.retryable).to.equal(false);
      expect(error.message).to.equal("Invalid \"cursor\"");

      const notFound = await fetchPage(async () => fakeResponse({ status: 404 }), "/x").catch(
        (e) => e
      );
      expect(notFound.retryable).to.equal(false);
    });

    it("a 200 without the cursor header (e.g. a sign-in page) is not retryable", async () => {
      const error = await fetchPage(
        async () => fakeResponse({ status: 200, body: "<html>", headers: {} }),
        "/x"
      ).catch((e) => e);

      expect(error).to.be.instanceOf(PageError);
      expect(error.retryable).to.equal(false);
    });

    it("a fetch aborted by cancel is ExportAborted, not a retryable error", async () => {
      const controller = new AbortController();
      controller.abort();

      const error = await fetchPage(
        async () => {
          throw new Error("aborted");
        },
        "/x",
        controller.signal
      ).catch((e) => e);

      expect(error).to.be.instanceOf(ExportAborted);
    });
  });

  describe("runExport", () => {
    it("writes every row exactly once with one header, across many pages", async () => {
      const server = fakeServer({ total: 23, perPage: 5 });
      const sink = memorySink();

      const result = await runExport({ loadPage: loaderFor(server), sink, sleep: noSleep });

      const text = sink.text();
      expect(text.startsWith(HEADER)).to.equal(true);
      expect(text.split(HEADER).length - 1).to.equal(1);
      expect(rowsIn(text)).to.deep.equal(
        Array.from({ length: 23 }, (_, i) => `Secret,Added,row-${i + 1}`)
      );
      expect(result.rows).to.equal(23);
      expect(result.pages).to.equal(5);
      expect(server.calls).to.deep.equal(["", "p5", "p10", "p15", "p20"]);
      expect(sink.closed).to.equal(true);
    });

    it("retries a failed page from the same cursor without losing or repeating rows", async () => {
      const server = fakeServer({
        total: 12,
        perPage: 4,
        failures: { p4: { status: 502, times: 2 }, p8: { status: 0, times: 1 } },
      });
      const sink = memorySink();
      const delays = [];

      await runExport({
        loadPage: loaderFor(server),
        sink,
        sleep: async (ms) => delays.push(ms),
      });

      expect(rowsIn(sink.text())).to.deep.equal(
        Array.from({ length: 12 }, (_, i) => `Secret,Added,row-${i + 1}`)
      );
      expect(server.calls).to.deep.equal(["", "p4", "p4", "p4", "p8", "p8"]);
      expect(delays).to.deep.equal([1000, 2000, 1000]);
    });

    it("gives up after the retry limit, aborts the sink and reports the error", async () => {
      const server = fakeServer({ total: 10, perPage: 5, failures: { p5: { status: 503, times: 99 } } });
      const sink = memorySink();
      const delays = [];

      const error = await runExport({
        loadPage: loaderFor(server),
        sink,
        sleep: async (ms) => delays.push(ms),
        retry: { maxRetries: 3 },
      }).catch((e) => e);

      expect(error).to.be.instanceOf(PageError);
      expect(error.status).to.equal(503);
      expect(server.calls.filter((c) => c === "p5")).to.have.length(4);
      expect(delays).to.deep.equal([1000, 2000, 4000]);
      expect(sink.aborted).to.equal(true);
      expect(sink.closed).to.equal(false);
    });

    it("does not retry a client error", async () => {
      const server = fakeServer({ total: 10, perPage: 5, failures: { "": { status: 400, times: 1 } } });
      const sink = memorySink();

      const error = await runExport({ loadPage: loaderFor(server), sink, sleep: noSleep }).catch(
        (e) => e
      );

      expect(error.status).to.equal(400);
      expect(server.calls).to.deep.equal([""]);
      expect(sink.aborted).to.equal(true);
    });

    it("handles an empty range (header only)", async () => {
      const server = fakeServer({ total: 0, perPage: 5 });
      const sink = memorySink();

      const result = await runExport({ loadPage: loaderFor(server), sink, sleep: noSleep });

      expect(sink.text()).to.equal(HEADER);
      expect(result.rows).to.equal(0);
      expect(sink.closed).to.equal(true);
    });

    it("stops if the cursor does not advance", async () => {
      const sink = memorySink();
      const loadPage = async () => ({ body: new Uint8Array(), rows: 0, nextCursor: "same" });
      let calls = 0;

      const error = await runExport({
        loadPage: async (cursor) => {
          calls++;
          return loadPage(cursor);
        },
        sink,
        sleep: noSleep,
      }).catch((e) => e);

      expect(error).to.be.instanceOf(PageError);
      expect(calls).to.equal(2);
      expect(sink.aborted).to.equal(true);
    });

    it("cancel stops the export and aborts the sink", async () => {
      const server = fakeServer({ total: 100, perPage: 5 });
      const controller = new AbortController();
      const sink = memorySink();
      const load = loaderFor(server);

      const error = await runExport({
        loadPage: (cursor, signal) => {
          if (cursor === "p10") controller.abort();
          return load(cursor, signal);
        },
        sink,
        signal: controller.signal,
        sleep: noSleep,
      }).catch((e) => e);

      expect(error).to.be.instanceOf(ExportAborted);
      expect(sink.aborted).to.equal(true);
      expect(sink.closed).to.equal(false);
      expect(server.calls).to.deep.equal(["", "p5", "p10"]);
    });

    it("reports progress in rows and bytes", async () => {
      const server = fakeServer({ total: 6, perPage: 3 });
      const updates = [];

      await runExport({
        loadPage: loaderFor(server),
        sink: memorySink(),
        sleep: noSleep,
        onProgress: (p) => updates.push(p),
      });

      expect(updates.map((u) => u.rows)).to.deep.equal([3, 6]);
      expect(updates[1].bytes).to.be.greaterThan(updates[0].bytes);
      expect(formatProgress({ rows: 12345, bytes: 3.5 * 1024 * 1024 })).to.equal(
        "12,345 rows · 3.5 MB"
      );
    });
  });

  describe("retryDelay", () => {
    it("backs off exponentially up to a cap", () => {
      const options = { baseDelayMs: 1000, maxDelayMs: 15000 };
      expect([0, 1, 2, 3, 4, 5].map((a) => retryDelay(a, options))).to.deep.equal([
        1000, 2000, 4000, 8000, 15000, 15000,
      ]);
    });
  });

  describe("blobSink", () => {
    it("downloads all pages as one file on close", async () => {
      const created = [];
      const clicked = [];
      const win = {
        Blob: function (parts, options) {
          this.parts = parts;
          this.type = options.type;
        },
        URL: {
          createObjectURL: (blob) => {
            created.push(blob);
            return "blob:1";
          },
          revokeObjectURL: () => {},
        },
        setTimeout: () => {},
      };
      const doc = {
        body: { appendChild: () => {} },
        createElement: () => {
          const link = { style: {}, remove: () => {} };
          link.click = () => clicked.push({ href: link.href, download: link.download });
          return link;
        },
      };

      const sink = blobSink(win, doc, "audit.csv");
      await sink.write(encoder.encode("a\r\n"));
      await sink.write(encoder.encode("b\r\n"));
      await sink.close();

      expect(created).to.have.length(1);
      expect(created[0].parts).to.have.length(2);
      expect(created[0].type).to.equal("text/csv");
      expect(clicked).to.deep.equal([{ href: "blob:1", download: "audit.csv" }]);
    });
  });

  describe("AuditCsvExport (page)", () => {
    let savedFile;

    function setupPage() {
      document.body.innerHTML = `
        <form id="audit_csv_export" action="/audit/csv" data-page-url="/audit/csv/page">
          <input name="from" value="2026-01-01">
          <input name="to" value="2026-01-31">
          <button type="submit">Export as CSV</button>
        </form>
        <div id="audit_csv_export_modal" class="dn">
          <p data-export-progress></p>
          <p data-export-status></p>
          <button type="button" data-export-cancel>Cancel</button>
        </div>`;

      savedFile = memorySink();
      window.showSaveFilePicker = async ({ suggestedName }) => {
        savedFile.name = suggestedName;
        return { createWritable: async () => savedFile };
      };
    }

    afterEach(() => {
      delete window.showSaveFilePicker;
      document.body.innerHTML = "";
    });

    const modal = () => document.getElementById("audit_csv_export_modal");

    function beforeUnloadPrevented() {
      const event = new window.Event("beforeunload", { cancelable: true });
      window.dispatchEvent(event);
      return event.defaultPrevented;
    }

    it("does nothing on a page without the export form", () => {
      document.body.innerHTML = "<div></div>";
      expect(AuditCsvExport.init()).to.equal(null);
    });

    it("exports page by page to the picked file, with the range, then closes the modal", async () => {
      setupPage();
      const server = fakeServer({ total: 9, perPage: 4 });
      const { urls, fetchFn } = fetchFor(server);
      const exporter = AuditCsvExport.init({ fetchFn, sleep: noSleep });

      await exporter.start();

      expect(savedFile.name).to.equal("audit_2026-01-01_2026-01-31.csv");
      expect(savedFile.closed).to.equal(true);
      expect(rowsIn(savedFile.text())).to.have.length(9);
      expect(urls[0]).to.equal("/audit/csv/page?from=2026-01-01&to=2026-01-31");
      expect(urls[1]).to.equal("/audit/csv/page?from=2026-01-01&to=2026-01-31&cursor=p4");
      expect(modal().classList.contains("dn")).to.equal(true);
      expect(beforeUnloadPrevented()).to.equal(false);
    });

    it("shows the keep-open modal and blocks unload while running; cancel ends both", async () => {
      setupPage();
      let release;
      const gate = new Promise((resolve) => (release = resolve));
      const server = fakeServer({ total: 10, perPage: 5 });

      const exporter = AuditCsvExport.init({
        fetchFn: async (url, options) => {
          const cursor = new URL(url, "http://x").searchParams.get("cursor") || "";
          if (cursor === "p5") {
            await gate;
            if (options.signal.aborted) throw new Error("aborted");
          }
          return fakeResponse(server.handle(cursor));
        },
        sleep: noSleep,
      });

      const running = exporter.start();
      await new Promise((resolve) => setTimeout(resolve, 0));

      expect(modal().classList.contains("dn")).to.equal(false);
      expect(exporter.running).to.equal(true);
      expect(beforeUnloadPrevented()).to.equal(true);
      expect(modal().querySelector("[data-export-progress]").textContent).to.match(/^5 rows/);

      modal().querySelector("[data-export-cancel]").click();
      release();
      await running;

      expect(exporter.running).to.equal(false);
      expect(modal().classList.contains("dn")).to.equal(true);
      expect(beforeUnloadPrevented()).to.equal(false);
      expect(savedFile.aborted).to.equal(true);
      expect(savedFile.closed).to.equal(false);
    });

    it("asks before a Turbo visit while running and stays when the user declines", async () => {
      setupPage();
      const exporter = AuditCsvExport.init({
        fetchFn: (_url, options) =>
          new Promise((_resolve, reject) =>
            options.signal.addEventListener("abort", () => reject(new Error("aborted")))
          ),
      });
      const running = exporter.start();
      await new Promise((resolve) => setTimeout(resolve, 0));

      window.confirm = () => false;
      const visit = new window.Event("turbo:before-visit", { cancelable: true });
      document.dispatchEvent(visit);

      expect(visit.defaultPrevented).to.equal(true);
      expect(exporter.running).to.equal(true);

      window.confirm = () => true;
      const leave = new window.Event("turbo:before-visit", { cancelable: true });
      document.dispatchEvent(leave);
      await running;

      expect(leave.defaultPrevented).to.equal(false);
      expect(exporter.running).to.equal(false);
      expect(beforeUnloadPrevented()).to.equal(false);
      delete window.confirm;
    });

    it("shows the error and keeps the modal open when the export fails", async () => {
      setupPage();
      const server = fakeServer({ total: 10, perPage: 5, failures: { p5: { status: 403, times: 9 } } });
      const { fetchFn } = fetchFor(server);
      const exporter = AuditCsvExport.init({ fetchFn, sleep: noSleep });

      await exporter.start();

      expect(modal().classList.contains("dn")).to.equal(false);
      expect(modal().querySelector("[data-export-status]").textContent).to.match(/^Export failed/);
      expect(modal().querySelector("[data-export-cancel]").textContent).to.equal("Close");
      expect(beforeUnloadPrevented()).to.equal(false);
      expect(savedFile.aborted).to.equal(true);

      modal().querySelector("[data-export-cancel]").click();
      expect(modal().classList.contains("dn")).to.equal(true);
    });

    it("does not start when the user closes the save dialog", async () => {
      setupPage();
      window.showSaveFilePicker = async () => {
        const error = new Error("closed");
        error.name = "AbortError";
        throw error;
      };
      let fetched = false;
      const exporter = AuditCsvExport.init({ fetchFn: async () => (fetched = true) });

      await exporter.start();

      expect(fetched).to.equal(false);
      expect(exporter.running).to.equal(false);
      expect(modal().classList.contains("dn")).to.equal(true);
    });

    describe("page teardown", () => {
      function hangingExporter() {
        let aborted = false;
        const exporter = AuditCsvExport.init({
          fetchFn: (_url, options) =>
            new Promise((_resolve, reject) =>
              options.signal.addEventListener("abort", () => {
                aborted = true;
                reject(new Error("aborted"));
              })
            ),
        });
        return { exporter, wasAborted: () => aborted };
      }

      const tick = () => new Promise((resolve) => setTimeout(resolve, 0));

      ["turbo:before-render", "turbo:before-cache"].forEach((name) => {
        it(`cancels a running export on ${name} (history restoration)`, async () => {
          setupPage();
          const { exporter, wasAborted } = hangingExporter();
          const running = exporter.start();
          await tick();
          expect(exporter.running).to.equal(true);

          document.dispatchEvent(new window.Event(name));
          await running;

          expect(wasAborted()).to.equal(true);
          expect(exporter.running).to.equal(false);
          expect(modal().classList.contains("dn")).to.equal(true);
          expect(beforeUnloadPrevented()).to.equal(false);
          expect(savedFile.aborted).to.equal(true);
          expect(savedFile.closed).to.equal(false);
        });
      });

      it("cancels a running export on dispose() (App.teardownPage)", async () => {
        setupPage();
        const { exporter, wasAborted } = hangingExporter();
        const running = exporter.start();
        await tick();

        exporter.dispose();
        await running;

        expect(wasAborted()).to.equal(true);
        expect(exporter.running).to.equal(false);
        expect(modal().classList.contains("dn")).to.equal(true);
        expect(beforeUnloadPrevented()).to.equal(false);
        expect(savedFile.aborted).to.equal(true);
      });

      it("leaves an idle export alone", () => {
        setupPage();
        const exporter = AuditCsvExport.init({ fetchFn: async () => ({}) });

        exporter.dispose();
        document.dispatchEvent(new window.Event("turbo:before-render"));

        expect(exporter.running).to.equal(false);
        expect(savedFile.aborted).to.equal(false);
      });

      it("leaves a finished export alone and keeps no stale listeners", async () => {
        setupPage();
        const server = fakeServer({ total: 10, perPage: 5 });
        const { fetchFn } = fetchFor(server);
        const exporter = AuditCsvExport.init({ fetchFn, sleep: noSleep });
        await exporter.start();
        expect(savedFile.closed).to.equal(true);

        exporter.dispose();
        document.dispatchEvent(new window.Event("turbo:before-render"));
        document.dispatchEvent(new window.Event("turbo:before-cache"));

        expect(savedFile.aborted).to.equal(false);
        expect(savedFile.closed).to.equal(true);
      });

      it("still asks for confirmation on a normal Turbo visit, then cancels at render", async () => {
        setupPage();
        const { exporter, wasAborted } = hangingExporter();
        const running = exporter.start();
        await tick();

        window.confirm = () => false;
        const declined = new window.Event("turbo:before-visit", { cancelable: true });
        document.dispatchEvent(declined);
        expect(declined.defaultPrevented).to.equal(true);
        expect(exporter.running).to.equal(true);
        expect(wasAborted()).to.equal(false);

        window.confirm = () => true;
        const accepted = new window.Event("turbo:before-visit", { cancelable: true });
        document.dispatchEvent(accepted);
        await running;
        delete window.confirm;

        expect(accepted.defaultPrevented).to.equal(false);
        expect(wasAborted()).to.equal(true);
        expect(exporter.running).to.equal(false);
      });

      it("asks before a Turbo form submit elsewhere and stops the submission when declined", async () => {
        setupPage();
        const other = document.createElement("form");
        document.body.appendChild(other);
        const { exporter, wasAborted } = hangingExporter();
        const running = exporter.start();
        await tick();

        let stopped = false;
        const detail = { formSubmission: { stop: () => (stopped = true) } };
        const fire = () => {
          const event = new window.CustomEvent("turbo:submit-start", {
            bubbles: true,
            cancelable: true,
            detail,
          });
          other.dispatchEvent(event);
          return event;
        };

        window.confirm = () => false;
        const declined = fire();
        expect(declined.defaultPrevented).to.equal(true);
        expect(stopped).to.equal(true);
        expect(exporter.running).to.equal(true);
        expect(wasAborted()).to.equal(false);

        stopped = false;
        window.confirm = () => true;
        const accepted = fire();
        await running;
        delete window.confirm;

        expect(accepted.defaultPrevented).to.equal(false);
        expect(stopped).to.equal(false);
        expect(wasAborted()).to.equal(true);
        expect(exporter.running).to.equal(false);
      });

      it("does not ask when a Turbo submit fires with no export running", () => {
        setupPage();
        const exporter = AuditCsvExport.init({ fetchFn: async () => ({}) });
        let asked = false;
        window.confirm = () => (asked = true);
        document.dispatchEvent(new window.Event("turbo:submit-start", { cancelable: true }));
        delete window.confirm;

        expect(asked).to.equal(false);
        expect(exporter.running).to.equal(false);
      });
    });
  });
});
