import { groupSponsorsByTier } from '@/hooks/useSponsors';
import type { SponsorWithLogo } from '@/lib/pub';
import SponsorLogo from '@/components/SponsorLogo';

export default function SponsorGroups({ sponsors, loading, error }: {
  sponsors: SponsorWithLogo[];
  loading: boolean;
  error: boolean;
}) {
  if (loading) return <p role="status" className="py-12 text-center text-white/60">Laddar sponsorer …</p>;
  if (error) return <p role="alert" className="py-12 text-center text-white/60">Sponsorerna kunde inte hämtas.</p>;
  if (!sponsors.length) return <p className="py-12 text-center text-white/60">Inga sponsorer har publicerats ännu.</p>;

  return (
    <div className="space-y-10">
      {groupSponsorsByTier(sponsors).map(({ name, sponsors: partners }) => (
        <section key={partners[0].tier_slug ?? ''}>
          <h3 className="font-heading font-bold text-xl text-white mb-5">{name}</h3>
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {partners.map(sponsor => (
              <article key={sponsor.id} className="glass-card p-5">
                <div className="bg-white rounded-xl p-4 mb-4 flex items-center justify-center min-h-24">
                  <SponsorLogo name={sponsor.name} logo={sponsor.logo} />
                </div>
                <h4 className="font-heading font-semibold text-white mb-1">
                  {sponsor.website && /^https?:\/\//i.test(sponsor.website) ? (
                    <a href={sponsor.website} target="_blank" rel="noopener noreferrer" className="hover:text-amber-400">
                      {sponsor.name}
                    </a>
                  ) : sponsor.name}
                </h4>
                {sponsor.description && <p className="text-sm text-white/60">{sponsor.description}</p>}
              </article>
            ))}
          </div>
        </section>
      ))}
    </div>
  );
}
