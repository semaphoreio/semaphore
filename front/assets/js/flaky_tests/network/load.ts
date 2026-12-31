import { useEffect, useState } from "preact/hooks";
import { Status } from "../types";

export const useLoad = <T>(url: URL | undefined, read: (body: any, headers: Headers) => T) => {
  const [loaded, setLoaded] = useState<{ data?: T, status: Status, }>({ status: Status.Loading });
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    if (!url) return;
    let closed = false;
    setLoaded(({ data }) => ({ data, status: Status.Loading }));

    fetch(url, { credentials: `same-origin` })
      .then(async (response) => {
        if (!response.ok) throw new Error(`${url.pathname} answered ${response.status}`);
        const data = read(await response.json(), response.headers);
        if (!closed) setLoaded({ data, status: Status.Loaded });
      })
      .catch((e) => {
        // eslint-disable-next-line no-console
        console.error(e);
        if (!closed) setLoaded(({ data }) => ({ data, status: Status.Error }));
      });

    return () => { closed = true; };
  }, [url?.href, attempt]);

  return { ...loaded, retry: () => setAttempt((count) => count + 1) };
};
