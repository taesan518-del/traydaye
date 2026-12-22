import type { ErrorEvent } from '@sentry/react-native';

import { scrubEvent } from '../sentryScrub';

// Codex re-review, finding 5, and San's decision: no message or other free text in any form.
const PERSONAL = [
  'Priya',
  'display_name=Priya',
  'priya@example.test',
  'email=priya%40example.test',
  'ABCDEFGHJK',
  'invite=ABCDE%2DFGHJK',
  '123456',
];
const BLOB = PERSONAL.join(' ');

it.each(PERSONAL)('drops %s from the message and the exception value', (text) => {
  const scrubbed = scrubEvent({
    type: undefined,
    message: `failed for ${text}`,
    exception: { values: [{ type: 'TypeError', value: `failed for ${text}` }] },
  });
  expect(scrubbed).toEqual({ message: 'APP_TYPE_ERROR', exception: { values: [{ type: 'TypeError' }] } });
});

it('keeps the error type, a fixed code and code locations', () => {
  const scrubbed = scrubEvent({
    type: undefined,
    event_id: 'a'.repeat(32),
    timestamp: 1,
    level: 'error',
    platform: 'javascript',
    environment: 'production',
    release: 'com.traydaye.app@1.0.0',
    dist: '1',
    debug_meta: {
      images: [{ type: 'sourcemap', code_file: 'app:///main.jsbundle', debug_id: '00000000-0000-4000-8000-000000000001' }],
    },
    exception: {
      values: [
        {
          type: 'AuthApiError',
          value: BLOB,
          stacktrace: { frames: [{ filename: 'app:///main.jsbundle', function: 'onJoin', lineno: 1, colno: 42, in_app: true }] },
        },
      ],
    },
  });
  expect(scrubbed).toEqual({
    message: 'AUTH_API',
    event_id: 'a'.repeat(32),
    timestamp: 1,
    level: 'error',
    platform: 'javascript',
    environment: 'production',
    release: 'com.traydaye.app@1.0.0',
    dist: '1',
    debug_meta: {
      images: [{ type: 'sourcemap', code_file: 'app:///main.jsbundle', debug_id: '00000000-0000-4000-8000-000000000001' }],
    },
    exception: {
      values: [
        { type: 'AuthApiError', stacktrace: { frames: [{ filename: 'app:///main.jsbundle', lineno: 1, colno: 42, in_app: true }] } },
      ],
    },
  });
});

it('lets no field carry free text, whatever is put in it', () => {
  const frame = {
    filename: `/Users/Priya/${BLOB}`, function: BLOB, module: BLOB, lineno: BLOB, colno: BLOB, in_app: BLOB,
    abs_path: BLOB, context_line: BLOB, pre_context: [BLOB], vars: { a: BLOB }, platform: BLOB, instruction_addr: BLOB,
  };
  const fields = [
    'event_id', 'timestamp', 'start_timestamp', 'level', 'platform', 'logger', 'server_name', 'release', 'dist',
    'environment', 'message', 'type', 'transaction', 'fingerprint', 'user', 'request', 'contexts', 'tags', 'extra',
    'breadcrumbs', 'modules', 'sdk', 'logentry', 'threads', 'spans', 'measurements', 'sdkProcessingMetadata', 'anything_new',
  ];
  const event = Object.fromEntries(fields.map((field) => [field, BLOB]));
  const scrubbed = scrubEvent({
    ...event,
    exception: { values: [{ type: BLOB, value: BLOB, module: BLOB, mechanism: { type: BLOB, data: { a: BLOB } }, stacktrace: { frames: [frame] } }] },
    debug_meta: { images: [{ type: 'sourcemap', code_file: `/Users/Priya/a`, debug_id: BLOB }, { type: BLOB, debug_id: BLOB }] },
  } as unknown as ErrorEvent);
  expect(scrubbed).toEqual({
    message: 'APP_UNKNOWN',
    exception: { values: [{ type: 'UnknownError', stacktrace: { frames: [{ filename: 'app:///other' }] } }] },
  });
});

it('does not mistake inherited property names for known error types', () => {
  expect(scrubEvent({ type: undefined, exception: { values: [{ type: 'constructor' }] } }).message).toBe('APP_UNKNOWN');
});
