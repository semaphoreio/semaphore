import { useState } from "preact/hooks";
import { useSearchParams } from "react-router-dom";
import * as components from "../components";
import { DefaultText, isSearchable, withValue } from "../filter_text";

export const FlakyTestsPage = () => {
  const [searchParams, setSearchParams] = useSearchParams();
  const [sort, setSort] = useState(components.Sorts[0]);
  const [labels, setLabels] = useState<string[]>([]);
  const query = searchParams.get(`query`) ?? DefaultText;
  const setQuery = (text: string) => setSearchParams({ query: text });

  return (
    <div className="bg-washed-gray mt4 pa3 pa4-l br3 ba b--black-075">
      <h2 className="f3 mb3">Which tests to fix first</h2>
      <components.FilterBar query={query} onQuery={setQuery} labels={labels}/>
      <components.TopFlakyCharts query={query}/>
      <components.FlakyTestList key={query} query={query} sort={sort} onSort={setSort} onQuery={setQuery}
        onFilter={(key, value) => setQuery(withValue(query, key, value))}
        onLabels={(seen) => setLabels((known) => [...new Set([...known, ...seen.filter((label) => label && isSearchable(label))])].sort())}/>
    </div>
  );
};
