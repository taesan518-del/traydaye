// Calendar days as plain 'YYYY-MM-DD' text in the member's own time zone. All arithmetic is on
// the date itself, in UTC, so no clock change or time zone can move a tray to another day.

export type Day = string;

const MONTHS = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

const pad = (value: number) => String(value).padStart(2, '0');

export function today(now = new Date()): Day {
  return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
}

/** The first day of the month a day is in. */
export function monthOf(day: Day): Day {
  return `${day.slice(0, 7)}-01`;
}

export function addMonths(month: Day, count: number): Day {
  const months = Number(month.slice(0, 4)) * 12 + Number(month.slice(5, 7)) - 1 + count;
  return `${Math.floor(months / 12)}-${pad((months % 12) + 1)}-01`;
}

/** Weeks of the month, Monday first, with null for the days that belong to another month. */
export function weeksOf(month: Day): (Day | null)[][] {
  const year = Number(month.slice(0, 4));
  const index = Number(month.slice(5, 7)) - 1;
  const length = new Date(Date.UTC(year, index + 1, 0)).getUTCDate();
  const before = (new Date(Date.UTC(year, index, 1)).getUTCDay() + 6) % 7;
  const cells: (Day | null)[] = Array.from({ length: before }, () => null);
  for (let date = 1; date <= length; date += 1) cells.push(`${month.slice(0, 8)}${pad(date)}`);
  while (cells.length % 7 !== 0) cells.push(null);
  return Array.from({ length: cells.length / 7 }, (_, week) => cells.slice(week * 7, week * 7 + 7));
}

export function monthName(month: Day): string {
  return `${MONTHS[Number(month.slice(5, 7)) - 1]} ${month.slice(0, 4)}`;
}

export function dayName(day: Day): string {
  return `${Number(day.slice(8, 10))} ${monthName(day)}`;
}

/** ", logged at 3:05 pm", on the member's clock, to tell two trays of one day apart. */
export function savedAt(time: string | undefined): string {
  const saved = new Date(time ?? '');
  if (Number.isNaN(saved.getTime())) return '';
  const hours = saved.getHours();
  return `, logged at ${hours % 12 || 12}:${pad(saved.getMinutes())} ${hours < 12 ? 'am' : 'pm'}`;
}

export function isDay(value: unknown): value is Day {
  return typeof value === 'string' && /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/.test(value);
}
