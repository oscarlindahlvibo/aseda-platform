import { Link } from 'react-router-dom';
import Hero from '@/components/Hero';
import LiveStats from '@/components/LiveStats';
import SponsorGroups from '@/components/SponsorGroups';
import { useSponsors } from '@/hooks/useSponsors';
import { Truck, Music, Trophy, Users, ArrowRight, Ticket } from 'lucide-react';

const FEATURES = [
  { icon: Truck, title: 'Häftiga ekipage', description: 'Se hundratals lastbilar från hela Norden. Rösta fram årets finaste lastbil på plats.', link: '/om' },
  { icon: Music, title: 'Scenunderhållning', description: 'Dansband, party och liveunderhållning på scen.', link: '/artister' },
  { icon: Trophy, title: 'Tävlingar & show', description: 'Truck-show, tävlingar och spännande föreläsningar för hela familjen.', link: '/om' },
  { icon: Users, title: 'Branschutställare', description: 'Möt lokala och nationella företag. Besök branschutställarna och upptäck nyheter.', link: '/sponsorer' },
];

export default function HomePage() {
  const sponsors = useSponsors();

  return (
    <>
      <Hero />

      <LiveStats sponsorCount={sponsors.sponsors.length} />

      <section id="features" className="relative section-pad overflow-hidden">
        <div className="absolute top-0 left-1/2 -translate-x-1/2 w-[600px] h-[600px] bg-amber-500/5 rounded-full blur-[120px]" />
        <div className="container-pad relative z-10">
          <div className="text-center mb-16">
            <span className="text-sm tracking-[0.2em] text-amber-400 font-medium uppercase">Upplevelser</span>
            <h2 className="mt-4 font-heading font-bold text-4xl md:text-5xl text-white">
              Tre dagar av <span className="text-gradient-amber">magi</span>
            </h2>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-6">
            {FEATURES.map((feature, i) => (
              <Link
                key={i}
                to={feature.link}
                className="glass-card p-7 hover:bg-white/[0.08] hover:border-amber-500/30 transition-all duration-300 group"
              >
                <div className="w-12 h-12 rounded-xl bg-amber-500/10 border border-amber-500/20 flex items-center justify-center mb-5 group-hover:scale-110 transition-transform">
                  <feature.icon className="w-6 h-6 text-amber-400" strokeWidth={2} />
                </div>
                <h3 className="font-heading font-semibold text-lg text-white mb-2">{feature.title}</h3>
                <p className="text-sm text-white/50 leading-relaxed mb-4">{feature.description}</p>
                <span className="inline-flex items-center gap-1 text-xs text-amber-400 font-medium group-hover:gap-2 transition-all">
                  Läs mer <ArrowRight className="w-3.5 h-3.5" />
                </span>
              </Link>
            ))}
          </div>
        </div>
      </section>

      <section className="relative section-pad overflow-hidden">
        <div className="absolute top-0 left-0 w-[400px] h-[400px] bg-amber-500/5 rounded-full blur-[100px]" />
        <div className="container-pad relative z-10">
          <div className="flex flex-col md:flex-row md:items-end justify-between mb-12 gap-4">
            <div>
              <span className="text-sm tracking-[0.2em] text-amber-400 font-medium uppercase">Våra sponsorer</span>
              <h2 className="mt-4 font-heading font-bold text-4xl md:text-5xl text-white">
                Tack till våra <span className="text-gradient-amber">partners</span>
              </h2>
            </div>
            <Link to="/sponsorer" className="inline-flex items-center gap-2 text-sm text-amber-400 hover:gap-3 transition-all">
              Alla sponsorer <ArrowRight className="w-4 h-4" />
            </Link>
          </div>

          <SponsorGroups {...sponsors} />
        </div>
      </section>

      <section className="relative section-pad bg-ink-950 overflow-hidden">
        <div className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-[800px] h-[400px] bg-amber-500/5 rounded-full blur-[150px]" />
        <div className="container-pad relative z-10 text-center">
          <h2 className="font-heading font-bold text-4xl md:text-6xl text-white mb-6">
            Redo att vara med?
          </h2>
          <p className="text-lg text-white/60 max-w-2xl mx-auto mb-10">
            Säkra din plats nu. Biljetterna säljs via vår bokningsmotor med säker betalning.
          </p>
          <Link to="/biljetter" className="btn-primary text-base px-8 py-4">
            <Ticket className="w-5 h-5" />
            Köp biljetter nu
          </Link>
        </div>
      </section>
    </>
  );
}
