import PageHeader from '@/components/PageHeader';

export default function ProgramPage() {
  return (
    <>
      <PageHeader
        badge="Program"
        title="Hela"
        highlight="programmet"
        subtitle="Se allt som händer under Åseda Truckmeet – från scenen till tävlingar och aktiviteter."
      />
      <section className="section-pad">
        <p className="container-pad py-12 text-center text-white/60">Programmet publiceras snart.</p>
      </section>
    </>
  );
}
