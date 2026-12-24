import type { ReportReason } from './api';

export const LOAD_FAILED = 'That didn’t load. Check your connection and try again.';
export const ACTION_FAILED = 'That didn’t work. Check your connection and try again.';
export const SEARCH_HINT = 'Type at least 2 letters of a first name, last name or username.';
export const NOBODY_FOUND = 'Nobody found. Check the spelling, or try their username.';
export const SLOW_DOWN = 'That’s a lot in a short time. Wait a while, then try again.';
export const PERSON_GONE = 'This member can’t be found.';
export const REPORTED = 'Thanks. San will look at it. They aren’t told that you reported them.';
export const BLOCK_EXPLAINED =
  'You won’t be friends, and neither of you can find the other. They aren’t told. You can unblock them in Settings.';

export const REPORT_REASONS: { reason: ReportReason; label: string }[] = [
  { reason: 'patient_info', label: 'Patient information in their name' },
  { reason: 'inappropriate', label: 'Inappropriate name' },
  { reason: 'harassment', label: 'Harassment' },
  { reason: 'other', label: 'Something else' },
];
