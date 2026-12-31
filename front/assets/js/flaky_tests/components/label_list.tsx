import { useContext, useState } from "preact/hooks";
import * as stores from "../stores";
import * as toolbox from "js/toolbox";
import { SendData } from "../network/request";
import { isSearchable } from "../filter_text";
import { Dropdown } from "./dropdown";
// eslint-disable-next-line @typescript-eslint/ban-ts-comment
// @ts-ignore
import { Notice } from "js/notice";

interface Props {
  testId: string;
  labels: string[];
  setLabels: (labels: string[]) => void;
  onFilter?: (label: string) => void;
}

export const LabelList = ({ testId, labels, setLabels, onFilter }: Props) => {
  const { baseURL } = useContext(stores.Config.Context);
  const [input, setInput] = useState(``);

  const add = (close: () => void) => {
    const label = input.trim();
    if (!label || labels.includes(label)) return close();

    SendData(`POST`, `${baseURL}/${testId}/labels`, { label })
      .then(() => {
        setLabels([...labels, label]);
        setInput(``);
        close();
      })
      .catch(() => Notice.error(`Failed to create label.`));
  };

  const remove = (label: string) => {
    SendData(`DELETE`, `${baseURL}/${testId}/labels/${encodeURIComponent(label)}`)
      .then(() => setLabels(labels.filter((l) => l !== label)))
      .catch(() => Notice.error(`Failed to delete label.`));
  };

  return (
    <div className="flaky-labels">
      {labels.filter(Boolean).map((label) => (
        <span key={label} className="flaky-label" style={{ backgroundColor: toolbox.Formatter.stringToHexColor(label, 25) }}>
          {onFilter && isSearchable(label)
            ? <button type="button" title={`Show only tests labelled ${label}`} onClick={() => onFilter(label)}>{label}</button>
            : label}
          <button type="button" aria-label={`Remove label ${label}`} onClick={() => remove(label)}>
            <toolbox.MaterializeIcon name="close" aria-hidden="true"/>
          </button>
        </span>
      ))}
      {labels.filter(Boolean).length < 3 &&
        <Dropdown title="Add a label" button="+ Label" buttonClass="flaky-link">
          {(close) =>
            <form className="flex items-center" onSubmit={(e) => { e.preventDefault(); add(close); }}>
              <input type="text" className="form-control w-100 mr2" aria-label="New label" value={input} onInput={(e) => setInput(e.currentTarget.value)}/>
              <button type="submit" className="btn btn-primary btn-small">Add</button>
            </form>}
        </Dropdown>}
    </div>
  );
};
