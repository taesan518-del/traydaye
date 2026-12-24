import { useFocusEffect } from 'expo-router';
import { useCallback, useRef, useState } from 'react';
import { AppState } from 'react-native';

/**
 * Loads something whenever the screen comes to the front or the app returns, and again on `reload`.
 * Only the latest answer counts. `load` must keep its identity between renders.
 */
export function useLoaded<T>(load: () => Promise<T>) {
  const [data, setData] = useState<T | undefined>(undefined);
  const [failed, setFailed] = useState(false);
  const latest = useRef(0);

  const reload = useCallback(async () => {
    const mine = ++latest.current;
    try {
      const next = await load();
      if (mine !== latest.current) return;
      setData(next);
      setFailed(false);
    } catch {
      if (mine === latest.current) setFailed(true);
    }
  }, [load]);

  useFocusEffect(
    useCallback(() => {
      void reload();
      const subscription = AppState.addEventListener('change', (state) => {
        if (state === 'active') void reload();
      });
      return () => {
        latest.current += 1;
        subscription.remove();
      };
    }, [reload]),
  );

  return { data, failed, reload };
}
