import "../spec_dom.js";
import { expect } from "chai";
import { describe, test } from "mocha";
import { ticketName } from "./actions";

describe(`Ticket name`, () => {
  [
    { url: `https://tracker.example.com/browse/SHOP-214`, name: `SHOP-214` },
    { url: `https://tracker.example.com/team/issue/WEB-7/fix-the-cart`, name: `WEB-7` },
    { url: `https://git.example.com/shop/web/issues/198`, name: `#198` },
    { url: `https://git.example.com/shop/web/issues/198/`, name: `#198` },
    { url: `https://tracker.example.com/tickets/fix-the-cart`, name: `Ticket` },
  ].forEach(({ url, name }) => {
    test(`is ${name} for ${url}`, () => {
      expect(ticketName(url)).to.equal(name);
    });
  });

  [`1`, `A`].forEach((character) => {
    test(`is Ticket for a very long text of ${character}`, () => {
      expect(ticketName(character.repeat(200_000))).to.equal(`Ticket`);
    });
  });
});
