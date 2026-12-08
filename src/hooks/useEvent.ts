import { useState, useEffect } from 'react';
import { supabase } from '@/lib/supabase';
import type { TruckmeetEvent } from '@/types';

export function useAllEvents() {
  const [events, setEvents] = useState<TruckmeetEvent[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    (async () => {
      const { data } = await supabase
        .from('events')
        .select('*')
        .order('year', { ascending: false });
      setEvents((data ?? []) as TruckmeetEvent[]);
      setLoading(false);
    })();
  }, []);

  return { events, loading };
}
