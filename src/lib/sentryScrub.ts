import type { ErrorEvent, Exception, StackFrame } from '@sentry/react-native';

// docs/privacy-rules.md: nothing personal goes to Sentry. A crash report is rebuilt from an
// allowlist (Codex finding 5): anything not named here is dropped, including request, user,
// breadcrumbs, extra, tags, attachments, frame variables and source lines, and every context
// except a few device and app fields. The only free text kept is the error message and
// exception value, and those are scrubbed.

const ALPHABET = '2-9A-HJKMNP-Za-hjkmnp-z';
// Any separator normalizeInviteCode strips: whitespace, ASCII and Unicode dashes.
const SEPARATOR = '[\\s\\-\\u2010-\\u2015]*';

const PATTERNS: [RegExp, string][] = [
  [/\bhttps?:\/\/\S+/gi, '[url]'],
  [/[^\s@]+@[^\s@]+\.[^\s@]+/g, '[email]'],
  [/\beyJ[\w-]+\.[\w-]+\.[\w-]+/g, '[token]'],
  // Invite codes in every spelling the app accepts: any case, with spaces or dashes anywhere.
  [new RegExp(`(^|[^0-9A-Za-z])[${ALPHABET}](?:${SEPARATOR}[${ALPHABET}]){9}(?![0-9A-Za-z])`, 'g'), '$1[code]'],
  // One-time codes and other long numbers.
  [/\d{4,}/g, '[number]'],
];

export function scrubText(text: string): string {
  return PATTERNS.reduce((out, [pattern, replacement]) => out.replace(pattern, replacement), text);
}

const CONTEXT_FIELDS: Record<string, readonly string[]> = {
  os: ['name', 'version', 'build'],
  device: ['family', 'model', 'simulator', 'arch'],
  app: ['app_version', 'app_build'],
  runtime: ['name', 'version'],
};

type Plain = Record<string, unknown>;

function pick(source: unknown, fields: readonly string[]): Plain | undefined {
  if (!source || typeof source !== 'object') return undefined;
  const out: Plain = {};
  for (const field of fields) {
    const value = (source as Plain)[field];
    // Primitives only: nested objects are never copied.
    if (typeof value === 'string') out[field] = scrubText(value);
    else if (typeof value === 'number' || typeof value === 'boolean') out[field] = value;
  }
  return Object.keys(out).length > 0 ? out : undefined;
}

function scrubContexts(contexts: ErrorEvent['contexts']): ErrorEvent['contexts'] {
  if (!contexts) return undefined;
  const out: Plain = {};
  for (const [name, fields] of Object.entries(CONTEXT_FIELDS)) {
    const kept = pick(contexts[name], fields);
    if (kept) out[name] = kept;
  }
  return Object.keys(out).length > 0 ? (out as ErrorEvent['contexts']) : undefined;
}

function scrubFrame(frame: StackFrame): StackFrame {
  return pick(frame, ['filename', 'function', 'module', 'lineno', 'colno', 'in_app', 'instruction_addr', 'platform']) ?? {};
}

function scrubException(value: Exception): Exception {
  const out: Exception = {};
  if (typeof value.type === 'string') out.type = scrubText(value.type);
  if (typeof value.value === 'string') out.value = scrubText(value.value);
  const mechanism = pick(value.mechanism, ['type', 'handled', 'synthetic']);
  if (mechanism) out.mechanism = mechanism as unknown as Exception['mechanism'];
  if (value.stacktrace?.frames) out.stacktrace = { frames: value.stacktrace.frames.map(scrubFrame) };
  return out;
}

const TOP_LEVEL_FIELDS = [
  'event_id',
  'timestamp',
  'start_timestamp',
  'level',
  'platform',
  'logger',
  'release',
  'dist',
  'environment',
] as const;

export function scrubEvent(event: ErrorEvent): ErrorEvent {
  const scrubbed: ErrorEvent = { type: event.type };
  for (const field of TOP_LEVEL_FIELDS) {
    const value = event[field];
    if (value !== undefined) (scrubbed as unknown as Plain)[field] = value;
  }
  // The SDK's own name and version, needed to process the report.
  const sdk = pick(event.sdk, ['name', 'version']);
  if (sdk) scrubbed.sdk = sdk as ErrorEvent['sdk'];
  // Binary image identifiers and addresses, needed to symbolicate native frames. File paths are
  // dropped, because on a simulator or a Mac they can contain a user name.
  if (event.debug_meta?.images) {
    scrubbed.debug_meta = {
      images: event.debug_meta.images.map(
        (image) =>
          pick(image, ['type', 'debug_id', 'code_id', 'image_addr', 'image_size', 'arch', 'uuid']) ?? {},
      ) as unknown as NonNullable<ErrorEvent['debug_meta']>['images'],
    };
  }
  if (typeof event.message === 'string') scrubbed.message = scrubText(event.message);
  if (event.exception?.values) {
    scrubbed.exception = { values: event.exception.values.map(scrubException) };
  }
  const contexts = scrubContexts(event.contexts);
  if (contexts) scrubbed.contexts = contexts;
  scrubbed.breadcrumbs = [];
  return scrubbed;
}
