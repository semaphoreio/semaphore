import { expect } from "chai";
import { describe, test } from "mocha";
import * as Filter from "./filter";
import { Filter as SavedFilter } from "../types/tests";

describe(`Filter store`, () => {
  const saved = SavedFilter.fromJSON({ id: `c0a8`, name: `Main branch`, value: `@git.branch:main` });

  [
    { name: `before the saved filters are loaded`, state: Filter.EmptyState, names: [] },
    { name: `with saved filters`, state: Filter.Reducer(Filter.EmptyState, { type: `SET_FILTERS`, value: [saved] }), names: [saved.name] },
  ].forEach(({ name, state, names }) => {
    test(`starts with the last 30 days up to today ${name}`, () => {
      expect(state.filters[0].value).to.equal(`@date.from:now-30d`);
      expect(state.filters.map((filter) => filter.name)).to.deep.equal([`Last 30 days`, `Current month`, `Previous month`, ...names]);
      expect(new Set(state.filters.map((filter) => filter.id)).size).to.equal(state.filters.length);
    });
  });
});
