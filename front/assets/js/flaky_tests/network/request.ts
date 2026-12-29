import $ from "jquery";

import { v4 as uuid } from 'uuid';
import { RequestStatus } from "../types";


export interface FetchResponse<T> {
  body?: T[];
  headers?: Headers;
  status: RequestStatus;
}

export const FilteredURL = (path: string, query: string): URL => {
  const url = new URL(path, location.origin);
  if (query) url.searchParams.set(`query`, encodeURIComponent(query.replace(/\*/g, `%`)));
  return url;
};

export async function FetchData<T>(url: URL): Promise<FetchResponse<T>> {
  try {
    const res = await fetch(url, { credentials: `same-origin` });
    const body = await res.json() as T[];
    if (res.ok && Array.isArray(body)) {
      return { body, headers: res.headers, status: RequestStatus.Success };
    }
  } catch (e) {
    // eslint-disable-next-line no-console
    console.error(e);
  }

  return { status: RequestStatus.Error };
}

export async function SendData(method: string, url: string, body?: unknown): Promise<Response> {
  const res = await fetch(new URL(url, location.origin), {
    method,
    credentials: `same-origin`,
    headers: Headers(`application/json`),
    body: body && JSON.stringify(body)
  });
  if (!res.ok) {
    throw new Error(`${method} ${url} answered ${res.status}`);
  }

  return res;
}

export const Headers = (contentType = `application/x-www-form-urlencoded`) => {
  return {
    'Content-Type': contentType,
    'Idempotency-Key': uuid(),
    'X-CSRF-Token': $(`meta[name='csrf-token']`).attr(`content`)
  };
};
