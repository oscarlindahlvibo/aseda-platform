import { Handshake } from 'lucide-react';

export default function LiveStats({ sponsorCount }: { sponsorCount: number }) {
  if (!sponsorCount) return null;

  return (
    <section className="section-pad bg-ink-950">
      <div className="container-pad text-center">
        <Handshake className="mx-auto mb-4 h-10 w-10 text-amber-400" aria-hidden="true" />
        <p className="font-heading font-bold text-3xl md:text-5xl text-white mb-1">
          {sponsorCount.toLocaleString('sv-SE')}
        </p>
        <p className="text-white/50 uppercase">Partners</p>
      </div>
    </section>
  );
}
