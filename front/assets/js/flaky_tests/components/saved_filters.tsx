import { useContext, useEffect, useState } from "preact/hooks";
import * as stores from "../stores";
import { RequestStatus } from "../types";
import { Filter } from "../types/tests";
import { FetchData, SendData } from "../network/request";
import { Dropdown } from "./dropdown";
import { MenuButton, Option } from "./filter_menus";
// eslint-disable-next-line @typescript-eslint/ban-ts-comment
// @ts-ignore
import { Notice } from "js/notice";

interface Props {
  query: string;
  onQuery: (query: string) => void;
}

export const SavedFilters = ({ query, onQuery }: Props) => {
  const config = useContext(stores.Config.Context);
  const [filters, setFilters] = useState<Filter[]>([]);
  const [failed, setFailed] = useState(false);
  const [chosenId, setChosenId] = useState<string>();

  useEffect(() => {
    void FetchData(new URL(config.filtersURL, location.origin)).then(({ status, body }) => {
      setFailed(status !== RequestStatus.Success);
      setFilters((body ?? []).map(Filter.fromJSON));
    });
  }, []);

  const chosen = filters.find(({ id }) => id === chosenId);
  const current = chosen?.value === query ? chosen : filters.find(({ value }) => value === query) ?? chosen;
  const changed = current && current.value !== query;

  const create = (name: string) => {
    SendData(`POST`, config.createFilterURL, { filter: { name, value: query } })
      .then((response) => response.json())
      .then((json) => {
        const filter = Filter.fromJSON(json);
        setFilters([...filters, filter]);
        setChosenId(filter.id);
        Notice.notice(`Filter "${name}" saved`);
      })
      .catch(() => Notice.error(`Failed to save the filter.`));
  };

  const update = (name: string, value = query) => {
    SendData(`PUT`, `${config.updateFilterURL}?filter_id=${current.id}`, { filter: { name, value } })
      .then(() => {
        setFilters(filters.map((filter) => filter.id === current.id ? { ...filter, name, value } : filter));
        setChosenId(current.id);
        Notice.notice(`Filter "${name}" saved`);
      })
      .catch(() => Notice.error(`Failed to save the filter.`));
  };

  const remove = () => {
    if (!confirm(`Delete the filter "${current.name}" for everyone in this project?`)) return;

    SendData(`DELETE`, `${config.removeFilterURL}?filter_id=${current.id}`)
      .then(() => {
        setFilters(filters.filter(({ id }) => id !== current.id));
        Notice.notice(`Filter "${current.name}" deleted`);
      })
      .catch(() => Notice.error(`Failed to delete the filter.`));
  };

  return (
    <Dropdown title="Saved filters" buttonClass="flaky-control" alignRight
      button={<MenuButton icon="bookmark">{current ? `${current.name}${changed ? ` (changed)` : ``}` : `Saved filters`}</MenuButton>}>
      {(close) => (
        <>
          <div className="flaky-options">
            {failed && <p className="red ma2">The saved filters didn&apos;t load.</p>}
            {!failed && filters.length === 0 && <p className="gray ma2">No saved filters yet.</p>}
            {filters.map(({ id, name, value }) => (
              <Option key={id} selected={id === current?.id} onClick={() => { setChosenId(id); onQuery(value); close(); }}>
                <span className="db b">{name}</span>
                <span className="db f6 gray">{value}</span>
              </Option>
            ))}
          </div>
          <SaveForm key={current?.id} current={current} changed={changed} onCreate={create} onUpdate={update} onRemove={remove}/>
        </>
      )}
    </Dropdown>
  );
};

interface SaveFormProps {
  current?: Filter;
  changed: boolean;
  onCreate: (name: string) => void;
  onUpdate: (name: string, value?: string) => void;
  onRemove: () => void;
}

const SaveForm = ({ current, changed, onCreate, onUpdate, onRemove }: SaveFormProps) => {
  const [name, setName] = useState(current?.name ?? ``);
  const wanted = name.trim();

  return (
    <form className="flaky-more" onSubmit={(e) => { e.preventDefault(); onCreate(wanted); }}>
      <label className="b db mb1" htmlFor="saved-filter-name">Name</label>
      <input id="saved-filter-name" type="text" className="form-control w-100" value={name} onInput={(e) => setName(e.currentTarget.value)}/>
      <div className="flaky-buttons mt2">
        <button type="submit" className="btn btn-primary btn-small" disabled={!wanted || wanted === current?.name}>Save as new</button>
        {current && <button type="button" className="btn btn-secondary btn-small" disabled={!wanted || wanted === current.name} onClick={() => onUpdate(wanted, current.value)}>Rename</button>}
        {changed && <button type="button" className="btn btn-secondary btn-small" onClick={() => onUpdate(current.name)}>Save changes</button>}
        {current && <button type="button" className="btn btn-secondary btn-small" onClick={onRemove}>Delete</button>}
      </div>
    </form>
  );
};
