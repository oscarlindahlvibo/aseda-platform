import { useCurrentEventQuery } from '@/hooks/usePubQuery';
import { getSponsors, type SponsorWithLogo } from '@/lib/pub';

export function useSponsors() {
  const { data, loading, error } = useCurrentEventQuery(getSponsors);
  return { sponsors: data ?? [], loading, error };
}

export function groupSponsorsByTier(sponsors: SponsorWithLogo[]) {
  const groups = new Map<string | null, { name: string; sponsors: SponsorWithLogo[] }>();
  for (const sponsor of sponsors) {
    const group = groups.get(sponsor.tier_slug);
    if (group) group.sponsors.push(sponsor);
    else groups.set(sponsor.tier_slug, { name: sponsor.tier_name ?? 'Övriga sponsorer', sponsors: [sponsor] });
  }
  return [...groups.values()];
}
