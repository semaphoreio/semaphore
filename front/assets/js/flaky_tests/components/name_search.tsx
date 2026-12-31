import { useEffect, useState } from "preact/hooks";
import * as toolbox from "js/toolbox";
import { valueOf, withValue } from "../filter_text";

interface Props {
  query: string;
  onQuery: (query: string) => void;
}

export const NameSearch = ({ query, onQuery }: Props) => {
  const [typed, setTyped] = useState<string | null>(null);
  const value = valueOf(query, `test.name`);
  const text = typed?.trim();
  const next = withValue(query, `test.name`, text && !/[*%]/.test(text) ? `*${text}*` : text);
  const changed = typed !== null && valueOf(next, `test.name`) !== value;

  useEffect(() => {
    if (changed) setTyped(null);
  }, [value]);

  useEffect(() => {
    if (!changed) return;
    const timer = setTimeout(() => onQuery(next), 500);
    return () => clearTimeout(timer);
  }, [typed, query]);

  return (
    <form className="flaky-search" role="search" onSubmit={(e) => { e.preventDefault(); if (changed) onQuery(next); }}>
      <toolbox.MaterializeIcon name="search" aria-hidden="true"/>
      <input type="search" className="flaky-control" aria-label="Find a test by name" placeholder="Find a test by name"
        value={typed ?? value?.replace(/^\*([^*]+)\*$/, `$1`) ?? ``} onInput={(e) => setTyped(e.currentTarget.value)}/>
    </form>
  );
};
