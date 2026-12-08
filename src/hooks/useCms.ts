import { useActiveEvent, useCurrentEventQuery, usePubQuery } from '@/hooks/usePubQuery';
import { getNews, getNewsArticle, getTruck, getTrucks, isSupabaseConfigured } from '@/lib/pub';

export function useNews() {
  const { event, loading, error } = useActiveEvent();
  const articles = usePubQuery(getNews, isSupabaseConfigured() && !loading && !error ? event?.id ?? '' : null);
  return { articles: articles.data ?? [], loading: loading || articles.loading, error: error || articles.error };
}

export function useNewsArticle(id: string | undefined) {
  const { data, loading, error } = usePubQuery(getNewsArticle, id ?? null);
  return { article: data ?? null, loading, error };
}

export function useTrucks() {
  const { data, loading, error } = useCurrentEventQuery(getTrucks);
  return { trucks: data ?? [], loading, error };
}

export function useTruck(id: string | undefined) {
  const { data, loading, error } = usePubQuery(getTruck, id ?? null);
  return { truck: data ?? null, loading, error };
}
