import { useContext, useState } from "preact/hooks";
import { FlakyTestItem } from "../types/flaky_test_item";
import { SendData } from "../network/request";
import { Dropdown } from "./dropdown";
import * as stores from "../stores";
import * as toolbox from "js/toolbox";
// eslint-disable-next-line @typescript-eslint/ban-ts-comment
// @ts-ignore
import { Notice } from "js/notice";

export const ticketName = (url: string): string => {
  if (url.length > 2000) return `Ticket`;

  const number = url.match(/\d+(?=\/?$)/)?.[0];
  return url.match(/[A-Z][A-Z0-9]*-\d+/)?.[0] ?? (number ? `#${number}` : `Ticket`);
};

export const Resolve = ({ item, resolved, setResolved }: { item: FlakyTestItem, resolved: boolean, setResolved: (resolved: boolean) => void, }) => {
  const config = useContext(stores.Config.Context);
  const [saving, setSaving] = useState(false);

  const onClick = () => {
    if (saving) return;
    setSaving(true);
    SendData(`POST`, `${config.baseURL}/${item.testId}/${resolved ? `undo_resolve` : `resolve`}`)
      .then(() => setResolved(!resolved))
      .catch(() => Notice.error(resolved ? `Failed to reopen the test.` : `Failed to resolve the test.`))
      .finally(() => setSaving(false));
  };

  return (
    <button type="button" className="flaky-button" aria-disabled={saving} onClick={onClick}
      title={resolved ? `Show this test among the open ones again` : `Move this test to the resolved ones. You can undo it.`}>
      <toolbox.MaterializeIcon name={resolved ? `undo` : `done_all`} aria-hidden="true"/>
      {resolved ? `Undo` : `Resolve`}
    </button>
  );
};

export const Ticket = ({ item }: { item: FlakyTestItem, }) => {
  const [url, setUrl] = useState(item.ticketUrl ?? ``);

  return (
    <Dropdown title={url ? `Ticket for this test` : `Create or link a ticket`} buttonClass="flaky-button" alignRight
      button={<><toolbox.MaterializeIcon name={url ? `assignment_turned_in` : `assignment_add`} aria-hidden="true"/>{url ? ticketName(url) : `Ticket`}</>}>
      {(close) => <TicketForm item={item} url={url} onSaved={(saved) => { setUrl(saved); close(); }}/>}
    </Dropdown>
  );
};

const TicketForm = ({ item, url, onSaved }: { item: FlakyTestItem, url: string, onSaved: (url: string) => void, }) => {
  const config = useContext(stores.Config.Context);
  const [input, setInput] = useState(url);

  const text = [
    `## Flaky test`,
    `**Test**: ${item.testName}`,
    `**Group**: ${item.testGroup}`,
    `**File**: ${item.testFile}`,
    `**Last failure**: ${item.latestDisruptionTimestamp.toString()}`,
    `**Commit**: ${item.latestDisruptionHash}`,
  ].join(`\n\n`);

  const save = (ticketUrl: string) => {
    SendData(`POST`, `${config.baseURL}/${item.testId}/ticket`, { ticket_url: ticketUrl })
      .then(() => onSaved(ticketUrl))
      .catch(() => Notice.error(`Failed to save the ticket.`));
  };

  const copy = () => {
    navigator.clipboard.writeText(text)
      .then(() => Notice.notice(`Ticket text copied`))
      .catch(() => Notice.error(`Failed to copy to clipboard`));
  };

  return (
    <form onSubmit={(e) => { e.preventDefault(); save(input.trim()); }}>
      {/^https?:\/\//.test(url) &&
        <a href={url} target="_blank" rel="noreferrer" className="flex items-center mb3">
          <toolbox.MaterializeIcon name="open_in_new" aria-hidden="true"/>Open {ticketName(url)}
        </a>}
      <label className="b db mb1" htmlFor={`ticket-url-${item.testId}`}>Link of the ticket</label>
      <input id={`ticket-url-${item.testId}`} type="text" className="form-control w-100" placeholder="https://" value={input}
        onInput={(e) => setInput(e.currentTarget.value)}/>
      <div className="flaky-buttons mt2">
        <button type="submit" className="btn btn-primary btn-small">Save</button>
        {url && <button type="button" className="btn btn-secondary btn-small" onClick={() => save(``)}>Unlink</button>}
      </div>
      <div className="flex items-center justify-between mt3 mb1">
        <label className="b" htmlFor={`ticket-text-${item.testId}`}>Text for a new ticket</label>
        <button type="button" className="flaky-link" onClick={copy}>Copy</button>
      </div>
      <textarea id={`ticket-text-${item.testId}`} className="form-control w-100 f6" rows={7} readOnly value={text}></textarea>
    </form>
  );
};
