import { Link } from 'react-router-dom';
import { Handshake } from 'lucide-react';
import PageHeader from '@/components/PageHeader';
import SponsorGroups from '@/components/SponsorGroups';
import { useSponsors } from '@/hooks/useSponsors';

export default function SponsorsPage() {
  const sponsors = useSponsors();

  return (
    <>
      <PageHeader badge="Sponsorer" title="Tack till våra" highlight="partners" />
      <section className="section-pad">
        <div className="container-pad">
          <SponsorGroups {...sponsors} />
          <div className="mt-16 glass-card p-8 md:p-12 text-center">
            <h2 className="font-heading font-bold text-2xl md:text-3xl text-white mb-4">Vill ditt företag vara med?</h2>
            <p className="text-white/60 max-w-2xl mx-auto mb-8">
              Kontakta oss för att prata om vilket sponsorpaket som passar ert företag.
            </p>
            <Link to="/kontakt" className="btn-primary">
              <Handshake className="w-5 h-5" />
              Kontakta oss
            </Link>
          </div>
        </div>
      </section>
    </>
  );
}
