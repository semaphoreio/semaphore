import "../spec_dom.js";
import { expect } from "chai";
import { describe, test, afterEach } from "mocha";
import { render } from "preact";
import * as stores from "../stores";
import { Pagination } from "./pagination";

describe(`Pagination`, () => {
  const root = document.createElement(`div`);
  afterEach(() => render(null, root));

  [
    { page: 1, totalPages: 0, more: false },
    { page: 1, totalPages: 1, more: false },
    { page: 1, totalPages: 2, more: true },
    { page: 2, totalPages: 3, more: true },
    { page: 3, totalPages: 3, more: false },
  ].forEach(({ page, totalPages, more }) => {
    test(`${more ? `offers` : `does not offer`} more tests on page ${page} of ${totalPages}`, () => {
      const asked: any[] = [];
      const state = { ...stores.FlakyTest.EmptyState, page, totalPages };
      render(
        <stores.FlakyTest.Context.Provider value={{ state, dispatch: (action) => asked.push(action), query: ``, setQuery: () => undefined }}>
          <Pagination/>
        </stores.FlakyTest.Context.Provider>, root);

      root.querySelector(`button`)?.click();
      expect(asked).to.deep.equal(more ? [{ type: `LOAD_PAGE`, page: page + 1 }] : []);
    });
  });
});
