import { State } from "./state"
import { Events } from "./events"

export var EventsFetcher = {
  gen: 0,

  init(options) {
    // Drop a loop left over from a previous job page before starting a new one.
    this.stop()

    this.controller = new AbortController()
    this.next = 0
    this.consecutiveErrorsCounter = 0
    this.maxConsecutiveErrors = options.maxConsecutiveErrors
    this.url = options.url
    this.token = options.token
    this.backOffInterval = options.backOffInterval
    this.regularInterval = options.regularInterval

    State.set("fetching", "in_progress")
  },

  // Invalidate continuations even if the response arrived before abort()
  // and a new job has already started by the time its body is decoded.
  stop() {
    this.gen++
    this.controller?.abort()
    this.controller = null
    clearTimeout(this.timeout)
    this.timeout = null
  },

  scheduleTick(interval, gen) {
    if (!this.controller || gen !== this.gen) { return }

    this.timeout = setTimeout(() => this.tick(gen), interval)
  },

  async tick(gen = this.gen) {
    if (!this.controller || gen !== this.gen) { return }

    try {
      const response = await fetch(this.fetchUrl(), {
        credentials: 'same-origin',
        headers: this.fetchHeaders(),
        signal: this.controller.signal
      })
      if (gen !== this.gen) { return }

      if (response.status !== 200) {
        throw new Error(`Log request returned ${response.status}`)
      }

      const data = await response.json()
      if (gen !== this.gen) { return }

      this.resetConsecutiveErrorsCounter()
      Events.addItems(data.events)
      this.next = data.next

      if (this.hasNoMoreEventsToFetch()) {
        this.finish()
        this.afterFinish()
      } else {
        this.scheduleTick(data.events.length ? this.regularInterval : this.backOffInterval, gen)
      }
    } catch (error) {
      if (gen !== this.gen) { return }

      this.consecutiveErrorsCounter += 1

      if (this.consecutiveErrorsCounter < this.maxConsecutiveErrors) {
        this.scheduleTick(this.backOffInterval, gen)
      } else {
        this.setFailureState()
        this.afterFinish()
      }
    }
  },

  setAfterFinish(callback) {
    this.afterFinishCallback = callback;
  },

  afterFinish() {
    if (this.afterFinishCallback) {
      this.afterFinishCallback()
    }
  },

  fetchUrl() {
    return this.url + "?token=" + this.next
  },

  fetchHeaders() {
    if (this.token) {
      return {
        "Authorization": `Bearer ${this.token}`
      };
    } else {
      return {};
    }
  },

  hasNoMoreEventsToFetch() {
    return this.next == null;
  },

  resetConsecutiveErrorsCounter() {
    this.consecutiveErrorsCounter = 0;
  },

  setFailureState() {
    State.set("fetching", "failure")
    State.set("failure_msg", "Something went wrong with fetching the log. Please contact Semaphore support.")
  },

  finish() {
    Events.stop()
    State.set("fetching", "finished")
  }
}
