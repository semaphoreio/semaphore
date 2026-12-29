import { Fragment } from "preact";
import { useContext, useEffect, useLayoutEffect, useReducer, useState } from "preact/hooks";
import * as stores from "../stores";
import * as types from "../types";
// eslint-disable-next-line @typescript-eslint/ban-ts-comment
// @ts-ignore
import { Notice } from "js/notice";
import * as components from "../components";
import { RequestStatus, Status } from "../types";
import { FetchData } from "../network/request";
import { HistoryItem } from "../types/flaky_test_item";
import { useSearchParams } from "react-router-dom";
import { withValue } from "../filter_text";


export const FlakyTestsPage = () => {
  const config = useContext(stores.Config.Context);
  const [state, dispatch] = useReducer(stores.FlakyTest.Reducer, {
    ...stores.FlakyTest.EmptyState,
    flakyUrl: config.flakyURL,
  });

  const [request, dispatchRequest] = useReducer(stores.Request.Reducer, {
    url: new URL(config.filtersURL, location.origin),
    status: types.RequestStatus.Zero,
  });

  // eslint-disable-next-line @typescript-eslint/no-unused-vars
  const [searchParams, setSearchParams] = useSearchParams();

  const [filterState, filterDispatch] = useReducer(stores.Filter.Reducer, {
    ...stores.Filter.EmptyState,
    query: searchParams.get(`query`),
  });

  const [sort, setSort] = useState(components.Sorts[0]);
  const query = filterState.query ?? ``;
  const setQuery = (value: string) => filterDispatch({ type: `SET_QUERY`, value });

  const selectDefaultFilter = () => {
    const filters = filterState.filters;
    const searchQuery = searchParams.get(`query`);
    if(!searchQuery && filters.length > 0) {
      filterDispatch({ type: `SET_CURRENT_FILTER`, value: filters[0] });
      return;
    }

    const filterToSelect = filters.find((filter) => filter.value == searchQuery);
    if(filterToSelect) {
      filterDispatch({ type: `SET_CURRENT_FILTER`, value: filterToSelect });
    } else {
      filterDispatch({ type: `SET_QUERY`, value: searchQuery });
    }
  };

  useLayoutEffect(() => {
    if(request.status == types.RequestStatus.Fetch) {
      dispatchRequest({ type: `SET_STATUS`, value: types.RequestStatus.Loading });
      fetch(request.url)
        .then((response) => response.json())
        .then((json) => {
          const filters = json.map(types.Tests.Filter.fromJSON) as types.Tests.Filter[];
          dispatchRequest({ type: `SET_STATUS`, value: types.RequestStatus.Success });
          filterDispatch({ type: `SET_FILTERS`, value: filters });
          selectDefaultFilter();
        })
        .catch((e) => {
          // eslint-disable-next-line no-console
          console.error(e);
          dispatchRequest({ type: `SET_STATUS`, value: types.RequestStatus.Error });
          Notice.error(`Loading filters failed`);
        });
    }
  }, [request.status]);

  useLayoutEffect(() => {
    dispatchRequest({ type: `FETCH` });
  }, []);


  const setFiltersFor = (url: URL) => {
    const filter = filterState.query?.replace(/\*/g, `%`);
    if (filter && filter.length > 0) {
      const esc = encodeURIComponent;
      url.searchParams.append(`query`, esc(filter));
    }
  };

  //fetch top charts
  useEffect( () => {
    if(request.status != types.RequestStatus.Success)
      return;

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
  }, [state.flakyUrl, filterState.query, request.status]);

  return (
    <Fragment>
      <stores.Filter.Context.Provider value={{ state: filterState, dispatch: filterDispatch }}>
        <stores.FlakyTest.Context.Provider value={{ state, dispatch, query: filterState.query, setQuery: () => null }}>
          <stores.Request.Context.Provider value={{ state: request, dispatch: dispatchRequest }}>
            <div className="bg-washed-gray mt4 pa3 pa4-l br3 ba b--black-075">
              <HeaderText/>
              <components.SearchFilter/>
              <components.TopFlakyCharts/>
              {request.status == types.RequestStatus.Success &&
                <components.FlakyTestList key={`${sort.name} ${query}`} query={query} sort={sort} onSort={setSort} onQuery={setQuery}
                  onFilter={(key, value) => setQuery(withValue(query, key, value))}/>}
            </div>
          </stores.Request.Context.Provider>
        </stores.FlakyTest.Context.Provider>
      </stores.Filter.Context.Provider>
    </Fragment>
  );
};

export const HeaderText = () => {
  return (
    <div className="mb4 flex items-center justify-between">
      <p className="measure mb0">
        Examine the performance, and spot potential problems and optimization opportunities across your test suite
      </p>
    </div>
  );
};
