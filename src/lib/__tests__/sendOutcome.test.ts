import { mustRelease, sendOutcome } from '../../../supabase/functions/_shared/send';

it.each([
  ['email_exists', { code: 'email_exists', status: 422 }, 'already_verified', true],
  ['an SMTP failure', { code: 'unexpected_failure', status: 500 }, 'not_sent', true],
  ['a refused address', { status: 400 }, 'not_sent', true],
  ['a gateway timeout', { status: 504 }, 'unknown', false],
  ['a lost connection', {}, 'unknown', false],
] as const)('%s', (_name, error, outcome, released) => {
  expect(sendOutcome(error, false)).toBe(outcome);
  expect(mustRelease(outcome)).toBe(released);
});

it('keeps the reservation after a successful send', () => {
  expect(sendOutcome(null, true)).toBe('sent');
  expect(mustRelease('sent')).toBe(false);
});

it('knows when all the emails allowed for now have gone, and forgets the address', () => {
  expect(sendOutcome({ code: 'over_email_send_rate_limit', status: 429 }, false)).toBe('busy');
  expect(mustRelease('busy')).toBe(true);
});
