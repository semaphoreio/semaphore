import { expect } from "chai";
import { CommandOutputEvent } from "./command_output_event";

const event = {timestamp: 1607430737, output: "Unpacking liblwp-mediatypes-perl (6.02-1) ..."}
const eventWithoutTimestamp = {output: "Unpacking liblwp-mediatypes-perl (6.02-1) ..."}
const eventWithoutOutput = {timestamp: 1607430737}

describe("CommandStartedEvent", () => {
  describe("constructor", () => {
    it("constructs object with output property", () => {
      let object = new CommandOutputEvent(event)
      expect(object).to.have.property("output");
    })

    it("constructs object with timestamp property", () => {
      let object = new CommandOutputEvent(event)
      expect(object).to.have.property("timestamp");
    })

    it("throws an error when output is missing in params", () => {
      expect(() => new CommandOutputEvent(eventWithoutOutput)).to.throw();
    })

    it("throws an error when timestamp is missing in params", () => {
      expect(() => new CommandOutputEvent(eventWithoutTimestamp)).to.throw();
    })
  })

  describe("forEachLine", () => {
    it("breaks up output into lines", () => {
      let event = new CommandOutputEvent({
        output: "Hello\nThere\nIncom",
        timestamp: 1
      })

      let result = []

      event.forEachLine((line, isComplete) => {
        result.push({line: line, isComplete: isComplete})
      })

      expect(result.length).to.equal(3)

      expect(result[0].line).to.equal("Hello")
      expect(result[0].isComplete).to.equal(true)

      expect(result[1].line).to.equal("There")
      expect(result[1].isComplete).to.equal(true)

      expect(result[2].line).to.equal("Incom")
      expect(result[2].isComplete).to.equal(false)
    })
  })

  describe("usePosixStyleNewLine", () => {
    it("replaces all occurrences of \r\n with \n", () => {
      let event = new CommandOutputEvent({
        output: "Hello\r\r\n\nThere\r\nIncom",
        timestamp: 1
      })

      event.usePosixStyleNewLine();
      expect(event.output).to.eql("Hello\nThere\nIncom")
    })

    it("collapses runs of carriage returns before a newline and blank lines", () => {
      let event = new CommandOutputEvent({
        output: "a\r\r\r\nb\n\n\nc\r\n\r\nd\rprogress\re",
        timestamp: 1
      })

      event.usePosixStyleNewLine();
      expect(event.output).to.eql("a\nb\nc\nd\rprogress\re")
    })

    it("keeps output without newlines untouched", () => {
      let event = new CommandOutputEvent({output: "no newline here", timestamp: 1})

      event.usePosixStyleNewLine();
      expect(event.output).to.eql("no newline here")
    })

    it("handles large events in linear time", () => {
      // 256 KB of blank lines and CRLFs took seconds with the old loop
      let event = new CommandOutputEvent({
        output: "\n".repeat(128 * 1024) + "x\r\n".repeat(40 * 1024),
        timestamp: 1
      })

      let start = Date.now()
      event.usePosixStyleNewLine();
      let elapsed = Date.now() - start

      expect(event.output).to.eql("\n" + "x\n".repeat(40 * 1024))
      expect(elapsed).to.be.below(200)
    })

    it("handles long carriage return runs without a newline in linear time", () => {
      let output = "x" + "\r".repeat(64 * 1024) + "x"
      let event = new CommandOutputEvent({ output: output, timestamp: 1 })

      let start = Date.now()
      event.usePosixStyleNewLine();
      let elapsed = Date.now() - start

      expect(event.output).to.eql(output)
      expect(elapsed).to.be.below(200)
    })
  })
})
