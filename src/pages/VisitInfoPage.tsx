import PageHeader from '@/components/PageHeader';

export default function VisitInfoPage() {
  return (
    <>
      <PageHeader
        badge="Besöksinformation"
        title="Allt du behöver"
        highlight="veta"
        subtitle="Hitta all praktisk information för ditt besök på Åseda Truckmeet."
      />
      <section className="section-pad">
        <p className="container-pad py-12 text-center text-white/60">Information kommer snart.</p>
      </section>
    </>
  );
}
