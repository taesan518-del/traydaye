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
