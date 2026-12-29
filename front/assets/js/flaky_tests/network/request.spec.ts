import { expect } from "chai";
import { describe, test, afterEach } from "mocha";
import { RequestStatus } from "../types";
import { FetchData } from "./request";

describe(`FetchData`, () => {
  const originalFetch = globalThis.fetch;
  afterEach(() => { globalThis.fetch = originalFetch; });

  const load = (answer: () => Promise<Response>) => {
    globalThis.fetch = answer;
    return FetchData<number>(new URL(`https://semaphore.test/list`));
  };

  test(`returns the list and its headers`, async () => {
    const response = await load(() => Promise.resolve(new Response(`[1,2]`, { headers: { "X-TOTAL-PAGES": `3` } })));
    expect(response.status).to.equal(RequestStatus.Success);
    expect(response.body).to.deep.equal([1, 2]);
    expect(response.headers.get(`X-TOTAL-PAGES`)).to.equal(`3`);
  });

  [
    { name: `a message comes instead of a list`, answer: () => Promise.resolve(new Response(`{"message":"unavailable"}`)) },
    { name: `the server answers with an error`, answer: () => Promise.resolve(new Response(`[]`, { status: 500 })) },
    { name: `the answer is not JSON`, answer: () => Promise.resolve(new Response(`<html>`)) },
    { name: `the request fails`, answer: () => Promise.reject(new TypeError(`Failed to fetch`)) },
  ].forEach(({ name, answer }) => {
    test(`fails when ${name}`, async () => {
      expect((await load(answer)).status).to.equal(RequestStatus.Error);
    });
  });
});
