import { addMonths, dayName, isDay, monthOf, today, weeksOf } from '../dates';

it('takes today from the phone’s own clock, not UTC', () => {
  // Built from local parts, so this holds in whichever time zone the tests run.
  expect(today(new Date(2026, 11, 31, 23, 59))).toBe('2026-12-31');
  expect(today(new Date(2027, 0, 1, 0, 1))).toBe('2027-01-01');
});

it('moves between months across a new year', () => {
  expect(monthOf('2026-12-31')).toBe('2026-12-01');
  expect(addMonths('2026-12-01', 1)).toBe('2027-01-01');
  expect(addMonths('2027-01-01', -1)).toBe('2026-12-01');
});

it('lays out a month from Monday', () => {
  const january = weeksOf('2027-01-01');
  // 1 January 2027 is a Friday.
  expect(january[0]).toEqual([null, null, null, null, '2027-01-01', '2027-01-02', '2027-01-03']);
  expect(january.at(-1)?.[6]).toBe('2027-01-31');
  expect(weeksOf('2028-02-01').flat().filter(Boolean)).toHaveLength(29);
  expect(january.every((week) => week.length === 7)).toBe(true);
});

it('names days and refuses anything that is not one', () => {
  expect(dayName('2026-12-03')).toBe('3 December 2026');
  expect(isDay('2026-12-03')).toBe(true);
  expect(isDay('2026-13-03')).toBe(false);
  expect(isDay(undefined)).toBe(false);
});
