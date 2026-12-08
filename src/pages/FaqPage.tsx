import PageHeader from '@/components/PageHeader';

export default function FaqPage() {
  return (
    <>
      <PageHeader
        badge="FAQ"
        title="Vanliga"
        highlight="frågor"
        subtitle="Hitta svar på de vanligaste frågorna om Åseda Truckmeet."
      />
      <section className="section-pad">
        <p className="container-pad py-12 text-center text-white/60">FAQ kommer snart.</p>
      </section>
    </>
  );
}
