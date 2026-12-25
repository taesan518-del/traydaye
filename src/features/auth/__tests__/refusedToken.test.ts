import { refusedToken } from '../../../../supabase/functions/_shared/auth';

it.each([400, 401, 403, 404])('Auth said no: %s', (status) => expect(refusedToken(status)).toBe(true));
it.each([0, 429, 500, 503, 504, undefined])('Auth could not be asked: %s', (status) =>
  expect(refusedToken(status)).toBe(false),
);
