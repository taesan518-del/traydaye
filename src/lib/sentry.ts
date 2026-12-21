import * as Sentry from '@sentry/react-native';

import { scrubEvent } from './sentryScrub';

// The DSN is a public identifier, not a secret. Without one, Sentry stays off.
const dsn = process.env.EXPO_PUBLIC_SENTRY_DSN;

export function initSentry(): void {
  if (!dsn) return;
  Sentry.init({
    dsn,
    // docs/privacy-rules.md: no personal data, replay, breadcrumbs, attachments or payloads.
    sendDefaultPii: false,
    maxBreadcrumbs: 0,
    beforeBreadcrumb: () => null,
    attachScreenshot: false,
    attachViewHierarchy: false,
    replaysSessionSampleRate: 0,
    replaysOnErrorSampleRate: 0,
    tracesSampleRate: 0,
    enableAutoPerformanceTracing: false,
    beforeSend: (event) => scrubEvent(event),
    beforeSendTransaction: () => null,
  });
}

export { Sentry };
