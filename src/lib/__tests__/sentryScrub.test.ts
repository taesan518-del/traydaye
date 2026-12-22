import type { ErrorEvent } from '@sentry/react-native';

import { scrubEvent, scrubText } from '../sentryScrub';

describe('scrubText', () => {
  it('removes URLs, email addresses, JWTs and long digit runs', () => {
    expect(scrubText('fetch https://abc.supabase.co/rest/v1/profiles?id=eq.1 failed')).toBe(
      'fetch [url] failed',
    );
    expect(scrubText('no user sam.lee@example.com')).toBe('no user [email]');
    expect(scrubText('token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl bad')).toBe('token [token] bad');
    expect(scrubText('code 123456 wrong')).toBe('code [number] wrong');
  });

  it('removes invite codes', () => {
    expect(scrubText('invite ABCDE23456 refused')).toBe('invite [code] refused');
    expect(scrubText('invite ABCDE-23456 refused')).toBe('invite [code] refused');
  });

  it('keeps ordinary text', () => {
    expect(scrubText('Cannot read property x of undefined')).toBe('Cannot read property x of undefined');
  });
});

describe('scrubEvent', () => {
  it('drops request, user, breadcrumbs, extra and tags, and scrubs messages', () => {
    const event = {
      type: undefined,
      message: 'failed for sam@example.com',
      request: { url: 'https://example.com', headers: { Authorization: 'Bearer x' } },
      user: { id: 'u1', email: 'sam@example.com', ip_address: '1.2.3.4' },
      breadcrumbs: [{ message: 'navigated to /me' }],
      extra: { body: 'secret' },
      tags: { screen: 'me' },
      exception: {
        values: [{ type: 'Error', value: 'GET https://x.supabase.co/auth/v1/user 401' }],
      },
    } as ErrorEvent;

    const scrubbed = scrubEvent(event);

    expect(scrubbed.message).toBe('failed for [email]');
    expect(scrubbed.request).toBeUndefined();
    expect(scrubbed.user).toBeUndefined();
    expect(scrubbed.breadcrumbs).toEqual([]);
    expect(scrubbed.extra).toBeUndefined();
    expect(scrubbed.tags).toBeUndefined();
    expect(scrubbed.exception?.values?.[0]?.value).toBe('GET [url] 401');
    expect(scrubbed.exception?.values?.[0]?.type).toBe('Error');
  });
});

// Codex finding 5: only allowlisted diagnostic fields leave the device.
describe('scrubEvent allowlist', () => {
  it('keeps only allowlisted fields, contexts and frame details', () => {
    const event = {
      type: undefined,
      event_id: 'abc123',
      level: 'error',
      platform: 'javascript',
      release: 'com.traydaye.app@1.0.0',
      environment: 'production',
      fingerprint: ['sam@example.com'],
      server_name: 'sams-iphone',
      modules: { secret: '1' },
      contexts: {
        os: { name: 'iOS', version: '27.3', kernel_version: 'sam-kernel' },
        device: { family: 'iOS', model: 'iPhone18,1', name: "Sam's iPhone" },
        app: { app_version: '1.0.0', app_build: '1', device_app_hash: 'hash' },
        signup: { email: 'sam@example.com' },
        state: { pendingInvite: { code: 'ABCDE23456' } },
      },
      exception: {
        values: [
          {
            type: 'TypeError',
            value: 'x is undefined',
            mechanism: { type: 'onerror', handled: false, data: { url: 'https://x.test' } },
            stacktrace: {
              frames: [
                {
                  filename: 'app:///main.jsbundle',
                  function: 'onContinue',
                  lineno: 10,
                  colno: 4,
                  in_app: true,
                  vars: { email: 'sam@example.com' },
                  context_line: 'const code = "ABCDE23456"',
                },
              ],
            },
          },
        ],
      },
    } as unknown as ErrorEvent;

    const scrubbed = scrubEvent(event);
    const text = JSON.stringify(scrubbed);

    expect(text).not.toContain('sam@example.com');
    expect(text).not.toContain('ABCDE23456');
    expect(text).not.toContain("Sam's iPhone");
    expect(text).not.toContain('sams-iphone');
    expect(text).not.toContain('sam-kernel');
    expect(text).not.toContain('https://x.test');
    expect(scrubbed.contexts).toEqual({
      os: { name: 'iOS', version: '27.3' },
      device: { family: 'iOS', model: 'iPhone18,1' },
      app: { app_version: '1.0.0', app_build: '1' },
    });
    expect(scrubbed.exception?.values?.[0]).toEqual({
      type: 'TypeError',
      value: 'x is undefined',
      mechanism: { type: 'onerror', handled: false },
      stacktrace: {
        frames: [{ filename: 'app:///main.jsbundle', function: 'onContinue', lineno: 10, colno: 4, in_app: true }],
      },
    });
    expect(scrubbed.event_id).toBe('abc123');
    expect(scrubbed.release).toBe('com.traydaye.app@1.0.0');
  });
});

describe('scrubText invite codes in every accepted spelling', () => {
  it.each(['abcde23456', 'ABCDE 23456', 'abcde – 23456', 'AB CD E2 34 56', 'abcde\u201023456'])(
    'removes %s',
    (code) => {
      expect(scrubText(`invite ${code} refused`)).toBe('invite [code] refused');
    },
  );

  it('keeps ordinary error text that is not a code', () => {
    expect(scrubText('Network request failed')).toBe('Network request failed');
    expect(scrubText('undefined is not a function')).toBe('undefined is not a function');
  });
});
