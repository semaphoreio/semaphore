import moment from "moment";
import * as toolbox from "js/toolbox";

const Day = `YYYY-MM-DD`;

export const monthOf = (day: moment.Moment) => ({
  from: day.clone().startOf(`month`).format(Day),
  to: day.clone().startOf(`month`).add(1, `month`).format(Day),
});

export const periodName = (from = `now-30d`, to?: string): string => {
  const days = from.match(/^now-(\d+)d$/)?.[1];
  if (days && !to) return `Last ${toolbox.Pluralize(parseInt(days), `day`, `days`)}`;

  const first = moment.utc(from, Day, true);
  if (first.isValid() && !to) return `Since ${first.format(`D MMM YYYY`)}`;

  const end = moment.utc(to, Day, true);
  if (!first.isValid() || !end.isValid()) return `Custom period`;
  if (monthOf(first).from === from && monthOf(first).to === to) return first.format(`MMMM YYYY`);

  const last = end.subtract(1, `day`);
  return `${first.format(first.year() === last.year() ? `D MMM` : `D MMM YYYY`)} – ${last.format(`D MMM YYYY`)}`;
};
