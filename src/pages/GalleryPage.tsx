import PageHeader from '@/components/PageHeader';

export default function GalleryPage() {
  return (
    <>
      <PageHeader
        badge="Galleri"
        title="Bilder från"
        highlight="eventen"
        subtitle="Se bilder från tidigare och aktuella Åseda Truckmeet-upplagor."
      />
      <section className="section-pad">
        <p className="container-pad py-12 text-center text-white/60">Inga album publicerade ännu.</p>
      </section>
    </>
  );
}
