import Constants from 'expo-constants';
import * as Sentry from '@sentry/react-native';

import { scrubEvent } from './sentryScrub';

// The DSN is a public identifier, not a secret. Without one, Sentry stays off.
const dsn = process.env.EXPO_PUBLIC_SENTRY_DSN;

/** Exported so the test sends real reports through exactly these settings. */
export function sentryOptions(): Sentry.ReactNativeOptions {
  return {
    dsn,
    // docs/privacy-rules.md: only the error type, a fixed code and code locations.
    // The native SDK sends its own crash reports, with the system's message text and device
    // details, without passing beforeSend. It stays off so scrubEvent sees everything.
    enableNative: false,
    enableAutoSessionTracking: false,
    sendClientReports: false,
    enableLogs: false,
    release: `com.traydaye.app@${Constants.expoConfig?.version ?? '0.0.0'}`,
    environment: __DEV__ ? 'development' : 'production',
    sendDefaultPii: false,
    maxBreadcrumbs: 0,
    beforeBreadcrumb: () => null,
    attachScreenshot: false,
    attachViewHierarchy: false,
    replaysSessionSampleRate: 0,
    replaysOnErrorSampleRate: 0,
    tracesSampleRate: 0,
    enableAutoPerformanceTracing: false,
    beforeSend: (event, hint) => {
      hint.attachments = [];
      return scrubEvent(event);
    },
    beforeSendTransaction: () => null,
  };
}

export function initSentry(): void {
  if (!dsn) return;
  Sentry.init(sentryOptions());
}

export { Sentry };
