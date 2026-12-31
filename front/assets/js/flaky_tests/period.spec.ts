import "./spec_dom.js";
import { expect } from "chai";
import { describe, test } from "mocha";
import moment from "moment";
import { monthOf, periodName } from "./period";

describe(`Period`, () => {
  [
    { from: undefined, to: undefined, name: `Last 30 days` },
    { from: `now-7d`, to: undefined, name: `Last 7 days` },
    { from: `now-1d`, to: undefined, name: `Last 1 day` },
    { from: `2026-12-01`, to: `2027-01-01`, name: `December 2026` },
    { from: `2026-12-03`, to: `2026-12-10`, name: `3 Dec – 9 Dec 2026` },
    { from: `2026-12-03`, to: `2027-01-05`, name: `3 Dec 2026 – 4 Jan 2027` },
    { from: `2026-12-03`, to: undefined, name: `Since 3 Dec 2026` },
    { from: `now-30d`, to: `now-7d`, name: `Custom period` },
    { from: undefined, to: `2026-12-03`, name: `Custom period` },
    { from: `yesterday`, to: undefined, name: `Custom period` },
  ].forEach(({ from, to, name }) => {
    test(`from ${from ?? `nothing`} to ${to ?? `nothing`} is ${name}`, () => {
      expect(periodName(from, to)).to.equal(name);
    });
  });

  test(`a month ends before the first day of the next one`, () => {
    expect(monthOf(moment.utc(`2026-12-29`))).to.deep.equal({ from: `2026-12-01`, to: `2027-01-01` });
    expect(monthOf(moment.utc(`2026-03-31`).subtract(1, `month`))).to.deep.equal({ from: `2026-02-01`, to: `2026-03-01` });
  });
});
