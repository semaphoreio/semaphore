import { useContext, useEffect, useReducer, useState } from "preact/hooks";
import * as stores from "../stores";
// eslint-disable-next-line @typescript-eslint/ban-ts-comment
// @ts-ignore
import { Notice } from "js/notice";
import * as components from "../components";
import { RequestStatus, Status } from "../types";
import { FetchData } from "../network/request";
import { HistoryItem } from "../types/flaky_test_item";
import { useSearchParams } from "react-router-dom";
import { DefaultText, withValue } from "../filter_text";


export const FlakyTestsPage = () => {
  const config = useContext(stores.Config.Context);
  const [state, dispatch] = useReducer(stores.FlakyTest.Reducer, {
    ...stores.FlakyTest.EmptyState,
    flakyUrl: config.flakyURL,
  });

  const [searchParams, setSearchParams] = useSearchParams();
  const [sort, setSort] = useState(components.Sorts[0]);
  const [labels, setLabels] = useState<string[]>([]);
  const query = searchParams.get(`query`) ?? DefaultText;
  const setQuery = (text: string) => setSearchParams({ query: text });

  const setFiltersFor = (url: URL) => {
    if (query) url.searchParams.set(`query`, encodeURIComponent(query.replace(/\*/g, `%`)));
  };

  //fetch top charts
  useEffect( () => {
    dispatch( { type: `SET_FLAKY_HISTORY`, value: [] });
    dispatch( { type: `SET_DISRUPTION_HISTORY`, value: [] });

    dispatch({ type: `SET_FLAKY_CHART_STATUS`, status: Status.Loading });
    dispatch({ type: `SET_DISRUPTION_CHART_STATUS`, status: Status.Loading });


    const fetchAllData = async () => {
      const disruptionHistoryURL = new URL(config.disruptionHistoryURL, location.origin);
      const flakyHistoryURL = new URL(config.flakyHistoryURL, location.origin);

      setFiltersFor(disruptionHistoryURL);
      setFiltersFor(flakyHistoryURL);

      const fetchDisruptionHistory = FetchData<HistoryItem>(disruptionHistoryURL);
      const fetchFlakyHistory = FetchData<HistoryItem>(flakyHistoryURL);

      const [ flakyHistoryRes, disruptionHistoryRes] = await Promise.all([ fetchFlakyHistory, fetchDisruptionHistory]);


      if (flakyHistoryRes.status == RequestStatus.Success) {
        dispatch({ type: `SET_FLAKY_HISTORY`, value: flakyHistoryRes.body });
        dispatch({ type: `SET_FLAKY_CHART_STATUS`, status: Status.Loaded });
      } else {
        dispatch({ type: `SET_FLAKY_CHART_STATUS`, status: Status.Error });
        Notice.error(`Failed to load flaky history chart.`);
      }

      if (disruptionHistoryRes.status == RequestStatus.Success) {
        dispatch({ type: `SET_DISRUPTION_HISTORY`, value: disruptionHistoryRes.body });
        dispatch({ type: `SET_DISRUPTION_CHART_STATUS`, status: Status.Loaded });
      } else {
        dispatch({ type: `SET_DISRUPTION_CHART_STATUS`, status: Status.Error });
        Notice.error(`Failed to load disruption history chart.`);
      }

    };
    fetchAllData().catch(() => Notice.error(`Failed to load.`));
  }, [query]);

  return (
    <stores.FlakyTest.Context.Provider value={{ state, dispatch, query, setQuery: () => null }}>
      <div className="bg-washed-gray mt4 pa3 pa4-l br3 ba b--black-075">
        <h2 className="f3 mb3">Which tests to fix first</h2>
        <components.FilterBar query={query} onQuery={setQuery} labels={labels}/>
        <components.TopFlakyCharts/>
        <components.FlakyTestList key={`${sort.name} ${query}`} query={query} sort={sort} onSort={setSort} onQuery={setQuery}
          onFilter={(key, value) => setQuery(withValue(query, key, value))}
          onLabels={(seen) => setLabels((known) => [...new Set([...known, ...seen.filter(Boolean)])].sort())}/>
      </div>
    </stores.FlakyTest.Context.Provider>
  );
};
