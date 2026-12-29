import $ from "jquery";

import { v4 as uuid } from 'uuid';
import { RequestStatus } from "../types";


export interface FetchResponse<T> {
  body?: T[];
  headers?: Headers;
  status: RequestStatus;
}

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

export const Headers = (contentType = `application/x-www-form-urlencoded`) => {
  return {
    'Content-Type': contentType,
    'Idempotency-Key': uuid(),
    'X-CSRF-Token': $(`meta[name='csrf-token']`).attr(`content`)
  };
};
