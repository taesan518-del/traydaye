import { useRef, useState } from 'react';

import { ACTION_FAILED, SLOW_DOWN } from './messages';

/**
 * Runs one action at a time, says so if it fails, then calls `after` either way: an action whose
 * answer was lost may still have happened, so the screen shows what the server has. `done` gets the
 * answer at once, without waiting for `after`.
 */
export function useAction(after: () => Promise<unknown> | void) {
  const running = useRef(false);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function run<T extends string>(key: string, action: () => Promise<T>, done?: (result: T) => void) {
    if (running.current) return;
    running.current = true;
    setBusy(key);
    setError(null);
    try {
      const result = await action();
      if (result === 'rate_limited') setError(SLOW_DOWN);
      done?.(result);
    } catch {
      setError(ACTION_FAILED);
    }
    await after();
    running.current = false;
    setBusy(null);
  }

  return { run, busy, error };
}
