// What Auth's answer to a request to email a code means. No imports, so Jest can test it.

export type SendOutcome =
  /** Auth created or found the user and sent the email. */
  | 'sent'
  /** The address was verified meanwhile. Nothing was sent; the app asks for a sign-in code. */
  | 'already_verified'
  /** The project has sent all the emails it may for now, so nothing was sent. */
  | 'busy'
  /** Auth answered that it failed, so nothing was sent. */
  | 'not_sent'
  /** After a timeout or lost connection the email may still have gone. */
  | 'unknown';

export function sendOutcome(error: { code?: string; status?: number } | null | undefined, hasUser: boolean): SendOutcome {
  if (!error) return hasUser ? 'sent' : 'unknown';
  if (error.code === 'email_exists') return 'already_verified';
  if (error.code === 'over_email_send_rate_limit') return 'busy';
  const { status } = error;
  return status !== undefined && status >= 400 && ![408, 502, 503, 504].includes(status) ? 'not_sent' : 'unknown';
}

/** Nothing was sent, so the hashed address must not be kept (docs/data-model.md, code_sends). */
export function mustRelease(outcome: SendOutcome): boolean {
  return outcome === 'already_verified' || outcome === 'busy' || outcome === 'not_sent';
}
