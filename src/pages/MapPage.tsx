import PageHeader from '@/components/PageHeader';

export default function MapPage() {
  return (
    <>
      <PageHeader
        badge="Områdeskarta"
        title="Hitta på"
        highlight="området"
        subtitle="Se var scenen, mat, toaletter och andra viktiga platser finns på eventområdet."
      />
      <section className="section-pad">
        <p className="container-pad py-12 text-center text-white/60">Kartan kommer snart.</p>
      </section>
    </>
  );
}
