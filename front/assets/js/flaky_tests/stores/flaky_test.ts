import { HistoryItem } from "../types/flaky_test_item";
import { Status } from "../types";
import { createContext } from "preact";
import { StateUpdater } from "preact/hooks";

export type Action =
    | { type: `SET_DISRUPTION_HISTORY`, value: HistoryItem[], }
    | { type: `SET_DISRUPTION_CHART_STATUS`, status: Status, }
    | { type: `SET_FLAKY_HISTORY`, value: HistoryItem[], }
    | { type: `SET_FLAKY_CHART_STATUS`, status: Status, }
    ;

export interface State {
  flakyUrl: string;
  disruptionHistory: HistoryItem[];
  disruptionHistoryStatus: Status;
  flakyHistory: HistoryItem[];
  flakyHistoryStatus: Status;
}


export const Reducer = (state: State, action: Action): State => {
  switch (action.type) {
    case `SET_DISRUPTION_HISTORY`:
      return {
        ...state,
        disruptionHistory: action.value,
      };
    case `SET_DISRUPTION_CHART_STATUS`:
      return {
        ...state,
        disruptionHistoryStatus: action.status,
      };

    case `SET_FLAKY_HISTORY`:
      return {
        ...state,
        flakyHistory: action.value,
      };
    case `SET_FLAKY_CHART_STATUS`:
      return {
        ...state,
        flakyHistoryStatus: action.status,
      };

  }
};

export const EmptyState: State = {
  flakyUrl: ``,
  disruptionHistory: [],
  disruptionHistoryStatus: Status.Empty,
  flakyHistory: [],
  flakyHistoryStatus: Status.Empty,
};

export const Context = createContext<{ state: State, dispatch: (a: Action) => void, query: string, setQuery: StateUpdater<string>, }>({ state: EmptyState, dispatch: () => undefined, query: ``, setQuery: () => undefined });
