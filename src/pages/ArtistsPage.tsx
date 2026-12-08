import PageHeader from '@/components/PageHeader';

export default function ArtistsPage() {
  return (
    <>
      <PageHeader
        badge="Scenunderhållning"
        title="Artister på"
        highlight="scenen"
        subtitle="En fantastisk blandning av dansband, eurodance, party och liveband som håller stämningen i topp hela helgen."
      />
      <section className="section-pad">
        <p className="container-pad py-12 text-center text-white/60">Inga artister har publicerats ännu.</p>
      </section>
    </>
  );
}
