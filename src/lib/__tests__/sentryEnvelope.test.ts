import * as Sentry from '@sentry/react-native';

import { sentryOptions } from '../sentry';

type Envelope = Parameters<ReturnType<NonNullable<Sentry.ReactNativeOptions['transport']>>['send']>[0];

// Sends real reports through the real SDK and our real settings, and reads what would go over the
// network, because the SDK adds to a report after beforeSend.
it('puts no free text in anything the SDK sends', async () => {
  const sent: Envelope[] = [];
  const secret = 'Priya';
  Sentry.init({
    ...sentryOptions(),
    dsn: 'https://public@sentry.example.test/1',
    transport: () => ({
      send: async (envelope) => {
        sent.push(envelope);
        return { statusCode: 200 };
      },
      flush: async () => true,
    }),
  });
  Sentry.setUser({ id: secret, username: secret });
  Sentry.setTag('t', secret);
  Sentry.setExtra('e', secret);
  Sentry.setContext('c', { secret });
  Sentry.addBreadcrumb({ message: secret });
  Sentry.getCurrentScope().addAttachment({ filename: `${secret}.txt`, data: secret });

  const named = new Error(`display_name=${secret}`, { cause: new TypeError(secret) });
  named.name = secret;
  Sentry.captureException(named);
  Sentry.captureMessage(secret);
  Sentry.captureException({ [secret]: secret });
  Sentry.captureException(new TypeError(secret));
  await Sentry.flush();

  const wire = JSON.stringify(sent);
  expect(wire).toContain('APP_TYPE_ERROR');
  expect(wire).toContain('"type":"UnknownError"');
  expect(wire).not.toContain(secret);
  // Only error events: no sessions, logs, attachments, client reports or transactions.
  const itemTypes = sent.flatMap(([, items]) => items.map(([header]) => header.type));
  expect(itemTypes).toHaveLength(4);
  expect(new Set(itemTypes)).toEqual(new Set(['event']));
  await Sentry.close();
});
