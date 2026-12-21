import type { ErrorEvent } from '@sentry/react-native';

// docs/privacy-rules.md: nothing personal goes to Sentry, and URLs, headers, breadcrumbs and
// attachments are removed before a crash report is sent.

const PATTERNS: [RegExp, string][] = [
  [/\bhttps?:\/\/\S+/gi, '[url]'],
  [/\b[\w.+-]+@[\w-]+(\.[\w-]+)+\b/g, '[email]'],
  [/\beyJ[\w-]+\.[\w-]+\.[\w-]+/g, '[token]'],
  // Invite codes, with or without the display dash.
  [/\b[2-9A-HJKMNP-Z]{5}-?[2-9A-HJKMNP-Z]{5}\b/g, '[code]'],
  // One-time codes and other long numbers.
  [/\d{4,}/g, '[number]'],
];

export function scrubText(text: string): string {
  return PATTERNS.reduce((out, [pattern, replacement]) => out.replace(pattern, replacement), text);
}

export function scrubEvent(event: ErrorEvent): ErrorEvent {
  const scrubbed: ErrorEvent = {
    ...event,
    request: undefined,
    user: undefined,
    breadcrumbs: [],
    extra: undefined,
    tags: undefined,
  };
  if (scrubbed.message) scrubbed.message = scrubText(scrubbed.message);
  if (scrubbed.exception?.values) {
    scrubbed.exception = {
      ...scrubbed.exception,
      values: scrubbed.exception.values.map((value) => ({
        ...value,
        value: value.value ? scrubText(value.value) : value.value,
      })),
    };
  }
  return scrubbed;
}
