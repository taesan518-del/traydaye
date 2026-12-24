import { useRef, useState } from 'react';

import { ACTION_FAILED, SLOW_DOWN } from './messages';

/**
 * Runs one action at a time, says so if it fails, then calls `after` either way: an action whose
 * answer was lost may still have happened, so the screen shows what the server has.
 */
export function useAction(after: () => Promise<unknown> | void) {
  const running = useRef(false);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function run<T extends string>(key: string, action: () => Promise<T>): Promise<T | null> {
    if (running.current) return null;
    running.current = true;
    setBusy(key);
    setError(null);
    let result: T | null = null;
    try {
      result = await action();
      if (result === 'rate_limited') setError(SLOW_DOWN);
    } catch {
      setError(ACTION_FAILED);
    }
    await after();
    running.current = false;
    setBusy(null);
    return result;
  }

  return { run, busy, error };
}
