import { ComponentChildren } from "preact";
import { useContext, useEffect, useState } from "preact/hooks";
import moment from "moment";
import * as stores from "../stores";
import * as toolbox from "js/toolbox";
import { FetchData } from "../network/request";
import { parse, valueOf, withValue } from "../filter_text";
import { monthOf, periodName } from "../period";
import { Dropdown } from "./dropdown";

interface Props {
  query: string;
  onQuery: (query: string) => void;
}

export const Option = ({ selected, onClick, children }: { selected?: boolean, onClick: () => void, children: ComponentChildren, }) => (
  <button type="button" className={`flaky-option ${selected ? `flaky-option-on` : ``}`} aria-current={selected} onClick={onClick}>{children}</button>
);

export const MenuButton = ({ icon, children }: { icon: string, children: ComponentChildren, }) => (
  <>
    <toolbox.MaterializeIcon name={icon} aria-hidden="true"/>
    <span className="flaky-value">{children}</span>
    <toolbox.MaterializeIcon name="expand_more" aria-hidden="true"/>
  </>
);

export const PeriodMenu = ({ query, onQuery }: Props) => {
  const from = valueOf(query, `date.from`);
  const to = valueOf(query, `date.to`);
  const name = periodName(from, to);
  const today = moment.utc();
  const presets = [
    ...[7, 14, 30, 90].map((days) => ({ from: `now-${days}d`, to: undefined as string })),
    monthOf(today),
    monthOf(today.clone().subtract(1, `month`)),
  ];

  return (
    <Dropdown title="Period" buttonClass="flaky-control" button={<MenuButton icon="calendar_today">{name}</MenuButton>}>
      {(close) => {
        const show = (first: string, end?: string) => {
          onQuery(withValue(withValue(query, `date.to`, end), `date.from`, first));
          close();
        };
        return (
          <>
            {presets.map((preset) => {
              const presetName = periodName(preset.from, preset.to);
              return <Option key={presetName} selected={presetName === name} onClick={() => show(preset.from, preset.to)}>{presetName}</Option>;
            })}
            <OwnDates from={from} to={to} onShow={show}/>
          </>
        );
      }}
    </Dropdown>
  );
};

const OwnDates = ({ from, to, onShow }: { from?: string, to?: string, onShow: (from: string, to?: string) => void, }) => {
  const isDay = /^\d{4}-\d{2}-\d{2}$/;
  const [first, setFirst] = useState(isDay.test(from) ? from : ``);
  const [last, setLast] = useState(isDay.test(to) ? moment.utc(to).subtract(1, `day`).format(`YYYY-MM-DD`) : ``);

  return (
    <form className="flaky-more" onSubmit={(e) => { e.preventDefault(); onShow(first, last && moment.utc(last).add(1, `day`).format(`YYYY-MM-DD`)); }}>
      <div className="flaky-days">
        <label>First day
          <input type="date" className="form-control w-100" required value={first} onInput={(e) => setFirst(e.currentTarget.value)}/>
        </label>
        <label>Last day
          <input type="date" className="form-control w-100" min={first} value={last} onInput={(e) => setLast(e.currentTarget.value)}/>
        </label>
      </div>
      <button type="submit" className="btn btn-primary btn-small mt2">Show these days</button>
    </form>
  );
};

export const BranchMenu = ({ query, onQuery }: Props) => {
  const branch = valueOf(query, `git.branch`);

  return (
    <Dropdown title="Branch" buttonClass={`flaky-control ${branch ? `flaky-control-on` : ``}`} button={<MenuButton icon="fork_right">{branch || `All branches`}</MenuButton>}>
      {(close) => <BranchSearch branch={branch} onPick={(name) => { onQuery(withValue(query, `git.branch`, name)); close(); }}/>}
    </Dropdown>
  );
};

const BranchSearch = ({ branch, onPick }: { branch?: string, onPick: (name?: string) => void, }) => {
  const config = useContext(stores.Config.Context);
  const [text, setText] = useState(``);
  const [found, setFound] = useState<{ text: string, names?: string[], }>();
  const wanted = text.trim();

  useEffect(() => {
    let closed = false;
    const url = new URL(`filtered_branches`, new URL(config.baseURL, location.origin));
    url.searchParams.set(`name_contains`, wanted);
    [`branch`, `tag`].forEach((type) => url.searchParams.append(`types[]`, type));
    const timer = setTimeout(() => {
      void FetchData<{ name: string, }>(url).then(({ body }) => {
        if (!closed) setFound({ text: wanted, names: body?.map(({ name }) => name) });
      });
    }, found ? 250 : 0);

    return () => {
      closed = true;
      clearTimeout(timer);
    };
  }, [wanted]);

  const pickFirst = (e: Event) => {
    e.preventDefault();
    const names = (found?.text === wanted && found.names) || [];
    if (wanted) onPick([wanted, `refs/tags/${wanted}`].find((name) => names.includes(name)) ?? names[0] ?? wanted);
  };

  return (
    <form onSubmit={pickFirst}>
      <input type="text" className="form-control w-100 mb2" aria-label="Find a branch" placeholder="Find a branch" value={text} onInput={(e) => setText(e.currentTarget.value)}/>
      <div className="flaky-options" aria-live="polite">
        {branch && !wanted && <Option onClick={() => onPick()}>All branches</Option>}
        {!found && <p className="gray ma2">Loading branches…</p>}
        {found && !found.names && <p className="red ma2">The branches didn&apos;t load. Type a whole name and press Enter.</p>}
        {found?.names?.length === 0 && <p className="gray ma2">No branch has “{found.text}” in its name.</p>}
        {found?.names?.map((name) => <Option key={name} selected={name === branch} onClick={() => onPick(name)}>{name}</Option>)}
      </div>
      {wanted &&
        <div className="flaky-more">
          <Option onClick={() => onPick(wanted.includes(`*`) ? wanted : `*${wanted}*`)}>All branches that match “{wanted}”</Option>
        </div>}
    </form>
  );
};

export const LabelMenu = ({ query, onQuery, labels }: Props & { labels: string[], }) => {
  const chosen = parse(query).filter(({ key, value }) => key === `label` && value).map(({ value }) => value);
  const names = chosen.map((label) => label.split(`,`).join(` or `)).join(`, `);

  return (
    <Dropdown title="Label" buttonClass={`flaky-control ${names ? `flaky-control-on` : ``}`} button={<MenuButton icon="label">{names || `Any label`}</MenuButton>}>
      {() => <LabelChoice chosen={chosen} labels={labels} onChoose={(next) => onQuery(withValue(query, `label`, ...(next.some((label) => label.includes(`,`)) ? next.slice(-1) : next)))}/>}
    </Dropdown>
  );
};

const LabelChoice = ({ chosen, labels, onChoose }: { chosen: string[], labels: string[], onChoose: (labels: string[]) => void, }) => {
  const [text, setText] = useState(``);

  const add = (e: Event) => {
    e.preventDefault();
    if (text.trim()) onChoose([...new Set([...chosen, text.trim()])]);
    setText(``);
  };

  return (
    <form onSubmit={add}>
      <div className="flex mb2">
        <input type="text" className="form-control w-100 mr2" aria-label="Another label" placeholder="Type a label" pattern={`[^":@']*`} title={`A label with ", ', : or @ can't be searched`} value={text} onInput={(e) => setText(e.currentTarget.value)}/>
        <button type="submit" className="btn btn-secondary btn-small">Add</button>
      </div>
      <div className="flaky-options">
        {[...new Set([...chosen, ...labels])].map((label) => (
          <label key={label} className="flaky-option">
            <input type="checkbox" className="mr2" checked={chosen.includes(label)}
              onChange={() => onChoose(chosen.includes(label) ? chosen.filter((other) => other !== label) : [...chosen, label])}/>
            {label.split(`,`).join(` or `)}
          </label>
        ))}
      </div>
      <p className="f6 gray mt2 mb0">{chosen.length > 1 ? `Shows the tests that have all of these labels.` : `The list has the labels of the tests you have opened here.`}</p>
    </form>
  );
};
