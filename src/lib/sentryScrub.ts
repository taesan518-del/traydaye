import type { ErrorEvent, Exception, StackFrame } from '@sentry/react-native';

// San, 22 Dec 2026: a crash report carries the error type, a fixed error code and code locations,
// and no error message or other free text. docs/privacy-rules.md lists the same thing.
//
// Every event is rebuilt from scratch. A string gets in only if it is one of the fixed values
// below or matches a strict machine format (a hex ID or a version number); numbers and booleans
// are kept for code locations. Everything else is dropped, whatever field it was in.

/** Error types we recognise, each with its fixed code. `name` is writable, so others are unknown. */
const ERROR_CODES: Record<string, string> = {
  Error: 'APP_ERROR',
  TypeError: 'APP_TYPE_ERROR',
  RangeError: 'APP_RANGE_ERROR',
  ReferenceError: 'APP_REFERENCE_ERROR',
  SyntaxError: 'APP_SYNTAX_ERROR',
  URIError: 'APP_URI_ERROR',
  EvalError: 'APP_EVAL_ERROR',
  AggregateError: 'APP_AGGREGATE_ERROR',
  AbortError: 'NET_ABORTED',
  AuthApiError: 'AUTH_API',
  AuthRetryableFetchError: 'AUTH_NETWORK',
  AuthSessionMissingError: 'AUTH_NO_SESSION',
  AuthUnknownError: 'AUTH_UNKNOWN',
  FunctionsFetchError: 'FUNCTION_NETWORK',
  FunctionsHttpError: 'FUNCTION_HTTP',
  FunctionsRelayError: 'FUNCTION_RELAY',
  PostgrestError: 'DATABASE_API',
  DeletionUnconfirmedError: 'DELETION_UNCONFIRMED',
};
const UNKNOWN_TYPE = 'UnknownError';
const UNKNOWN_CODE = 'APP_UNKNOWN';

const LEVELS = ['fatal', 'error', 'warning', 'log', 'info', 'debug'];
const PLATFORMS = ['javascript', 'node'];
const ENVIRONMENTS = ['production', 'development'];
// The app's own bundles. Any other file name could be a path with someone's name in it.
const BUNDLES = ['main.jsbundle', 'index.android.bundle'];
const OTHER_FILE = 'app:///other';

const EVENT_ID = /^[0-9a-f]{32}$/;
const DEBUG_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const RELEASE = /^com\.traydaye\.app@\d{1,3}\.\d{1,3}\.\d{1,3}(\+\d{1,6})?$/;
const DIST = /^\d{1,6}$/;

const oneOf = <T>(value: T, allowed: readonly string[]): T | undefined =>
  typeof value === 'string' && allowed.includes(value) ? value : undefined;
const matching = (value: unknown, format: RegExp): string | undefined =>
  typeof value === 'string' && format.test(value) ? value : undefined;
const number = (value: unknown): number | undefined =>
  typeof value === 'number' && Number.isFinite(value) ? value : undefined;

function errorType(type: unknown): string {
  return typeof type === 'string' && Object.hasOwn(ERROR_CODES, type) ? type : UNKNOWN_TYPE;
}

function bundleFile(filename: unknown): string {
  const name = typeof filename === 'string' ? filename.split('/').pop() : undefined;
  return name !== undefined && BUNDLES.includes(name) ? `app:///${name}` : OTHER_FILE;
}

/** Drops keys whose value was refused, so nothing is sent as null. */
function compact<T extends object>(value: T): T {
  return Object.fromEntries(Object.entries(value).filter(([, v]) => v !== undefined)) as T;
}

// Function names are left out: Sentry finds them from the location and our source map.
function location(frame: StackFrame): StackFrame {
  return compact({
    filename: bundleFile(frame.filename),
    lineno: number(frame.lineno),
    colno: number(frame.colno),
    in_app: typeof frame.in_app === 'boolean' ? frame.in_app : undefined,
  });
}

function exception(value: Exception): Exception {
  const frames = value.stacktrace?.frames;
  return compact({
    type: errorType(value.type),
    stacktrace: frames ? { frames: frames.map(location) } : undefined,
  });
}

/** Links bundle locations to our source maps. */
function sourceMaps(event: ErrorEvent): ErrorEvent['debug_meta'] {
  const images = (event.debug_meta?.images ?? []).flatMap((image) => {
    if (image.type !== 'sourcemap') return [];
    const debugId = matching(image.debug_id, DEBUG_ID);
    return debugId ? [{ type: 'sourcemap' as const, code_file: bundleFile(image.code_file), debug_id: debugId }] : [];
  });
  return images.length > 0 ? { images } : undefined;
}

export function scrubEvent(event: ErrorEvent): ErrorEvent {
  const values = event.exception?.values?.map(exception);
  // Sentry lists the error that was thrown last, after the errors that caused it.
  const thrown = values?.[values.length - 1]?.type;
  return compact<ErrorEvent>({
    type: undefined,
    // The fixed error code. Never the original message.
    message: (thrown !== undefined && ERROR_CODES[thrown]) || UNKNOWN_CODE,
    exception: values ? { values } : undefined,
    event_id: matching(event.event_id, EVENT_ID),
    timestamp: number(event.timestamp),
    level: oneOf(event.level, LEVELS),
    platform: oneOf(event.platform, PLATFORMS),
    environment: oneOf(event.environment, ENVIRONMENTS),
    release: matching(event.release, RELEASE),
    dist: matching(event.dist, DIST),
    debug_meta: sourceMaps(event),
  });
}
