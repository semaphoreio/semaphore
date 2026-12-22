//
// Audit log CSV export, page by page.
//
// A single streamed response is cut by the 30 s edge timeout on large logs,
// so the browser asks for one page at a time (GET /audit/csv/page), follows
// the cursor the server returns and writes each page straight to disk with
// showSaveFilePicker when the browser has it, or collects the pages in a Blob
// and saves it at the end. A failed page is retried from the same cursor, so
// no row is lost or written twice. The server sends the CSV header only on
// the first page.
//

export const NEXT_CURSOR_HEADER = "x-audit-next-cursor";
export const ROWS_HEADER = "x-audit-rows";

export class ExportAborted extends Error {
  constructor() {
    super("Export cancelled");
    this.name = "ExportAborted";
  }
}

export class PageError extends Error {
  // status: HTTP status, or 0 for a network error.
  constructor(message, status, retryable) {
    super(message);
    this.name = "PageError";
    this.status = status;
    this.retryable =
      retryable !== undefined
        ? retryable
        : status === 0 || status === 408 || status === 429 || status >= 500;
  }
}

export function pageUrl(baseUrl, { from, to, cursor }) {
  const params = new URLSearchParams();
  if (from) params.set("from", from);
  if (to) params.set("to", to);
  if (cursor) params.set("cursor", cursor);

  const query = params.toString();
  if (!query) return baseUrl;

  return baseUrl + (baseUrl.includes("?") ? "&" : "?") + query;
}

// Same names as the one-shot /audit/csv download.
export function exportFilename({ from, to }) {
  if (!from && !to) return "audit.csv";

  return `audit_${from || "start"}_${to || "now"}.csv`;
}

function throwIfAborted(signal) {
  if (signal && signal.aborted) throw new ExportAborted();
}

export function abortableSleep(ms, signal) {
  return new Promise((resolve, reject) => {
    if (signal && signal.aborted) return reject(new ExportAborted());

    const onAbort = () => {
      clearTimeout(timer);
      reject(new ExportAborted());
    };

    const timer = setTimeout(() => {
      if (signal) signal.removeEventListener("abort", onAbort);
      resolve();
    }, ms);

    if (signal) signal.addEventListener("abort", onAbort, { once: true });
  });
}

//
// Fetches one page. Resolves to { body: Uint8Array, rows, nextCursor }, where
// an empty nextCursor means the export is complete.
//
export async function fetchPage(fetchFn, url, signal) {
  let response;

  try {
    response = await fetchFn(url, {
      // No Accept header: the browser pipeline only accepts html, and the
      // browser default (*/*) is what lets this request through it.
      credentials: "same-origin",
      signal,
    });
  } catch (error) {
    throwIfAborted(signal);
    throw new PageError(`Network error: ${error.message}`, 0);
  }

  if (!response.ok) {
    let message = "";
    try {
      message = (await response.text()).slice(0, 200);
    } catch (_error) {
      message = "";
    }

    throw new PageError(message || `HTTP ${response.status}`, response.status);
  }

  const nextCursor = response.headers.get(NEXT_CURSOR_HEADER);

  // A page without the cursor header is not ours, e.g. a sign-in page after
  // the session expired. Retrying won't help.
  if (nextCursor === null) {
    throw new PageError(
      "Unexpected response from the server. Reload the page and try again.",
      response.status,
      false
    );
  }

  let buffer;
  try {
    buffer = await response.arrayBuffer();
  } catch (error) {
    throwIfAborted(signal);
    throw new PageError(`Network error: ${error.message}`, 0);
  }

  const rows = parseInt(response.headers.get(ROWS_HEADER) || "0", 10) || 0;

  return { body: new Uint8Array(buffer), rows, nextCursor };
}

export const RETRY_DEFAULTS = {
  maxRetries: 6,
  baseDelayMs: 1000,
  maxDelayMs: 15000,
};

export function retryDelay(attempt, { baseDelayMs, maxDelayMs }) {
  return Math.min(maxDelayMs, baseDelayMs * Math.pow(2, attempt));
}

async function withRetry(load, { signal, sleep, onRetry, ...options }) {
  for (let attempt = 0; ; attempt++) {
    throwIfAborted(signal);

    try {
      return await load();
    } catch (error) {
      if (error instanceof ExportAborted) throw error;
      if (!(error instanceof PageError) || !error.retryable) throw error;
      if (attempt >= options.maxRetries) throw error;

      const delayMs = retryDelay(attempt, options);
      onRetry({ attempt: attempt + 1, maxRetries: options.maxRetries, error, delayMs });
      await sleep(delayMs, signal);
    }
  }
}

//
// Runs the export to completion.
//
// loadPage(cursor, signal) -> { body, rows, nextCursor }
// sink                     -> { write(chunk), close(), abort() }
// onProgress({ rows, bytes, pages, retrying })
//
// Resolves to { rows, bytes, pages } once the sink is closed. On failure or
// cancel the sink is aborted (nothing half-written is kept) and the error is
// rethrown; a cancel rejects with ExportAborted.
//
export async function runExport({
  loadPage,
  sink,
  signal,
  onProgress = () => {},
  sleep = abortableSleep,
  retry = {},
}) {
  const options = { ...RETRY_DEFAULTS, ...retry };
  const progress = { rows: 0, bytes: 0, pages: 0, retrying: null };
  let cursor = "";

  try {
    for (;;) {
      const page = await withRetry(() => loadPage(cursor, signal), {
        ...options,
        signal,
        sleep,
        onRetry: (retrying) => onProgress({ ...progress, retrying }),
      });

      throwIfAborted(signal);
      await sink.write(page.body);

      progress.rows += page.rows;
      progress.bytes += page.body.byteLength;
      progress.pages += 1;
      onProgress({ ...progress, retrying: null });

      if (!page.nextCursor) break;

      if (page.nextCursor === cursor) {
        throw new PageError("The export stopped advancing.", 200, false);
      }

      cursor = page.nextCursor;
    }

    throwIfAborted(signal);
    await sink.close();

    return { rows: progress.rows, bytes: progress.bytes, pages: progress.pages };
  } catch (error) {
    try {
      await sink.abort();
    } catch (_abortError) {
      // the original error is the one worth reporting
    }

    throw error;
  }
}

// Streams to a file the user picked. Chrome and Edge write to a temporary file
// and only replace the target on close(), so abort() leaves nothing behind.
export async function openFileSink(win, suggestedName) {
  const handle = await win.showSaveFilePicker({
    suggestedName,
    types: [{ description: "CSV file", accept: { "text/csv": [".csv"] } }],
  });
  const writable = await handle.createWritable();

  return {
    write: (chunk) => writable.write(chunk),
    close: () => writable.close(),
    abort: () => writable.abort(),
  };
}

// Fallback: keeps the pages in memory and downloads one Blob at the end.
export function blobSink(win, doc, filename) {
  let parts = [];

  return {
    write: async (chunk) => {
      parts.push(chunk);
    },
    close: async () => {
      const blob = new win.Blob(parts, { type: "text/csv" });
      parts = [];

      const url = win.URL.createObjectURL(blob);
      const link = doc.createElement("a");
      link.href = url;
      link.download = filename;
      link.style.display = "none";
      doc.body.appendChild(link);
      link.click();
      link.remove();

      win.setTimeout(() => win.URL.revokeObjectURL(url), 60000);
    },
    abort: async () => {
      parts = [];
    },
  };
}

export function formatProgress({ rows, bytes }) {
  const mb = (bytes / (1024 * 1024)).toFixed(1);

  return `${rows.toLocaleString("en-US")} rows · ${mb} MB`;
}

//
// Binds the "Export as CSV" form on the audit log page.
//
export class AuditCsvExport {
  static init({ doc = document, win = window, ...deps } = {}) {
    const form = doc.getElementById("audit_csv_export");
    const modal = doc.getElementById("audit_csv_export_modal");

    if (!form || !modal || !form.dataset.pageUrl) return null;

    return new AuditCsvExport({ form, modal, doc, win, ...deps });
  }

  constructor({ form, modal, doc, win, fetchFn, sleep, retry }) {
    this.form = form;
    this.modal = modal;
    this.doc = doc;
    this.win = win;
    this.fetchFn = fetchFn || ((...args) => win.fetch(...args));
    this.sleep = sleep || abortableSleep;
    this.retry = retry || {};

    this.progressEl = modal.querySelector("[data-export-progress]");
    this.statusEl = modal.querySelector("[data-export-status]");
    this.cancelButton = modal.querySelector("[data-export-cancel]");

    this.controller = null;
    this.running = false;

    this.onBeforeUnload = (event) => {
      event.preventDefault();
      event.returnValue = "";
      return "";
    };

    // Turbo visits don't unload the page, so beforeunload never fires for them.
    this.onTurboBeforeVisit = (event) => {
      if (!this.running) return;

      if (this.win.confirm("An audit log export is in progress. Leave the page and stop it?")) {
        this.cancel();
      } else {
        event.preventDefault();
      }
    };

    // A Turbo form submit elsewhere on the page ends in a render that would
    // cancel the export, so it gets the same confirmation. Declining stops
    // the submission. The export form itself is not a Turbo submission.
    this.onTurboSubmitStart = (event) => {
      if (!this.running || event.target === this.form) return;

      if (this.win.confirm("An audit log export is in progress. Leave the page and stop it?")) {
        this.cancel();
      } else {
        const submission = event.detail && event.detail.formSubmission;
        if (submission && typeof submission.stop === "function") submission.stop();
        event.preventDefault();
      }
    };

    // Back/Forward restores a page through Turbo without turbo:before-visit or
    // beforeunload, so the page being replaced or cached has to stop the export
    // itself. (Normal visits were already confirmed by turbo:before-visit.)
    this.onPageReplaced = () => this.dispose();

    this.form.addEventListener("submit", (event) => {
      event.preventDefault();
      this.start();
    });

    this.cancelButton.addEventListener("click", () => {
      if (this.running) {
        this.cancel();
      } else {
        this.hideModal();
      }
    });
  }

  range() {
    const value = (name) => {
      const input = this.form.querySelector(`[name="${name}"]`);
      return input ? input.value.trim() : "";
    };

    return { from: value("from"), to: value("to") };
  }

  async openSink(filename) {
    if (typeof this.win.showSaveFilePicker === "function") {
      try {
        return await openFileSink(this.win, filename);
      } catch (error) {
        // The user closed the picker: no export.
        if (error && error.name === "AbortError") return null;
        // Anything else (blocked by policy, not a secure context): fall back.
      }
    }

    return blobSink(this.win, this.doc, filename);
  }

  async start() {
    if (this.running) return;

    const range = this.range();
    const baseUrl = this.form.dataset.pageUrl;

    // Must run first, while the submit still counts as a user gesture.
    const sink = await this.openSink(exportFilename(range));
    if (!sink) return;

    this.running = true;
    this.controller = new AbortController();
    this.win.addEventListener("beforeunload", this.onBeforeUnload);
    this.doc.addEventListener("turbo:before-visit", this.onTurboBeforeVisit);
    this.doc.addEventListener("turbo:submit-start", this.onTurboSubmitStart);
    this.doc.addEventListener("turbo:before-render", this.onPageReplaced);
    this.doc.addEventListener("turbo:before-cache", this.onPageReplaced);
    this.showModal();

    try {
      await runExport({
        loadPage: (cursor, signal) =>
          fetchPage(this.fetchFn, pageUrl(baseUrl, { ...range, cursor }), signal),
        sink,
        signal: this.controller.signal,
        sleep: this.sleep,
        retry: this.retry,
        onProgress: (progress) => this.renderProgress(progress),
      });

      this.stop();
      this.hideModal();
    } catch (error) {
      this.stop();

      if (error instanceof ExportAborted) {
        this.hideModal();
      } else {
        this.renderError(error);
      }
    }
  }

  cancel() {
    if (this.controller) this.controller.abort();
  }

  // The page is going away or being cached: cancel a running export, drop the
  // guards and hide the modal so a cached snapshot doesn't restore it. Does
  // nothing for an idle or finished export.
  dispose() {
    if (!this.running) return;

    this.cancel();
    this.stop();
    this.hideModal();
  }

  stop() {
    this.running = false;
    this.controller = null;
    this.win.removeEventListener("beforeunload", this.onBeforeUnload);
    this.doc.removeEventListener("turbo:before-visit", this.onTurboBeforeVisit);
    this.doc.removeEventListener("turbo:submit-start", this.onTurboSubmitStart);
    this.doc.removeEventListener("turbo:before-render", this.onPageReplaced);
    this.doc.removeEventListener("turbo:before-cache", this.onPageReplaced);
  }

  showModal() {
    this.progressEl.textContent = "Starting...";
    this.statusEl.textContent = "";
    this.cancelButton.textContent = "Cancel";
    this.modal.classList.remove("dn");
  }

  hideModal() {
    this.modal.classList.add("dn");
  }

  renderProgress(progress) {
    this.progressEl.textContent = formatProgress(progress);

    if (progress.retrying) {
      const { attempt, maxRetries, error, delayMs } = progress.retrying;
      const seconds = Math.round(delayMs / 1000);
      this.statusEl.textContent =
        `A page failed (${error.message}). Retrying in ${seconds} s, ` +
        `attempt ${attempt} of ${maxRetries}.`;
    } else {
      this.statusEl.textContent = "";
    }
  }

  renderError(error) {
    this.statusEl.textContent = `Export failed: ${error.message}`;
    this.cancelButton.textContent = "Close";
  }
}
