import { expect } from "chai";
import { afterEach, before, beforeEach, describe, test } from "mocha";
import { createRequire } from "module";
import type * as ReactModule from "react";
import type * as ReactDOMModule from "react-dom/client";
import type * as TestUtilsModule from "react-dom/test-utils";
import type * as RouterModule from "react-router-dom";

import { UNKNOWN_AGENT_PATH_REDIRECT } from "./fallback";

describe(`the catch-all route under a self-hosted agent`, () => {
  let React: typeof ReactModule;
  let ReactDOM: typeof ReactDOMModule;
  let TestUtils: typeof TestUtilsModule;
  let Router: typeof RouterModule;

  let container: HTMLElement;
  let root: ReturnType<typeof ReactDOM.createRoot>;

  // Specs resolve "react" to preact, but the router runs on React itself: load both unmapped.
  const load = <T>(name: string) => createRequire(__filename)(name) as T;

  before(() => {
    React = load<typeof ReactModule>(`react`);
    ReactDOM = load<typeof ReactDOMModule>(`react-dom/client`);
    TestUtils = load<typeof TestUtilsModule>(`react-dom/test-utils`);
    Router = load<typeof RouterModule>(`react-router-dom`);
  });

  beforeEach(() => {
    (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
    container = document.createElement(`div`);
    document.body.appendChild(container);
    root = ReactDOM.createRoot(container);
  });

  afterEach(() => {
    TestUtils.act(() => root.unmount());
    container.remove();
  });

  const visit = (path: string) => {
    const h = React.createElement;
    const { MemoryRouter, Navigate, Outlet, Route, Routes, useLocation } = Router;
    const Agent = () => h(`div`, null, h(`span`, { id: `path` }, useLocation().pathname), h(Outlet, null));

    TestUtils.act(() => {
      root.render(
        h(
          MemoryRouter,
          { initialEntries: [path] },
          h(
            Routes,
            null,
            h(
              Route,
              { path: `/self_hosted/:agent`, element: h(Agent, null) },
              h(Route, { path: `settings`, element: h(`span`, { id: `settings` }) }),
              h(Route, { path: `*`, element: h(Navigate, { to: UNKNOWN_AGENT_PATH_REDIRECT, replace: true }) })
            )
          )
        )
      );
    });

    return container.querySelector(`#path`).textContent;
  };

  test(`sends an unknown path back to the agent page`, () => {
    expect(visit(`/self_hosted/my-agent/unknown`)).to.equal(`/self_hosted/my-agent`);
  });

  test(`sends a nested unknown path back to the agent page`, () => {
    expect(visit(`/self_hosted/my-agent/unknown/deeper`)).to.equal(`/self_hosted/my-agent`);
  });

  test(`leaves a known child route alone`, () => {
    expect(visit(`/self_hosted/my-agent/settings`)).to.equal(`/self_hosted/my-agent/settings`);
    expect(container.querySelector(`#settings`)).to.not.equal(null);
  });
});
