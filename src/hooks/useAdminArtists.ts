import { useState, useEffect } from 'react';
import { supabase } from '@/lib/supabase';
import type { Artist } from '@/types';

export function useAdminArtists() {
  const [artists, setArtists] = useState<Artist[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    if (!import.meta.env.VITE_SUPABASE_URL || !import.meta.env.VITE_SUPABASE_ANON_KEY) {
      setArtists([]);
      setLoading(false);
      return;
    }
    (async () => {
      const { data } = await supabase
        .from('artists')
        .select('*')
        .eq('is_active', true)
        .order('display_order', { ascending: true });
      setArtists((data ?? []) as Artist[]);
      setLoading(false);
    })().catch(() => setLoading(false));
  }, []);

  return { artists, loading };
}
