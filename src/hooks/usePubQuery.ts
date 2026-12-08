import { useEffect, useState } from 'react';
import { getCurrentEvent } from '@/lib/pub';

type QueryState<T> = { key: string; data?: T; error?: true };

export function usePubQuery<T>(load: (key: string) => Promise<T>, key: string | null, refreshMs?: number) {
  const [state, setState] = useState<QueryState<T>>();

  useEffect(() => {
    if (key === null) return;

    let disposed = false;
    let timer: ReturnType<typeof setTimeout>;
    async function refresh(queryKey: string) {
      try {
        const data = await load(queryKey);
        if (!disposed) setState({ key: queryKey, data });
      } catch {
        if (!disposed) setState({ key: queryKey, error: true });
      } finally {
        if (!disposed && refreshMs) timer = setTimeout(() => void refresh(queryKey), refreshMs);
      }
    }

    void refresh(key);
    return () => {
      disposed = true;
      clearTimeout(timer);
    };
  }, [key, load, refreshMs]);

  return {
    data: state?.key === key ? state.data : undefined,
    loading: key !== null && state?.key !== key,
    error: state?.key === key && Boolean(state.error),
  };
}

export function useActiveEvent() {
  const { data, loading, error } = usePubQuery(getCurrentEvent, '');
  return { event: data ?? null, loading, error };
}

export function useCurrentEventQuery<T>(load: (eventId: string) => Promise<T>, refreshMs?: number) {
  const { event, loading, error } = useActiveEvent();
  const result = usePubQuery(load, event?.id ?? null, refreshMs);
  return { event, data: result.data, loading: loading || result.loading, error: error || result.error };
}
