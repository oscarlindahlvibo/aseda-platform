import PageHeader from '@/components/PageHeader';
import PretixWidget, { pretixShopUrl } from '@/components/PretixWidget';
import { useCountdown } from '@/hooks/useCountdown';
import { useCurrentEventQuery } from '@/hooks/usePubQuery';
import { formatDate } from '@/lib/formatDate';
import { getTicketProducts, type PubTicketProduct, type SaleStatus } from '@/lib/pub';

const SALE_LABELS: Record<SaleStatus, string> = {
  not_started: 'Släpps snart',
  not_live: 'Försäljningen har inte öppnat',
  ended: 'Försäljningen är avslutad',
  available: 'Biljetter finns',
  few_left: 'Få kvar',
  sold_out: 'Slutsåld',
  unknown: 'Se tillgänglighet i biljettshoppen',
};

function TicketCard({ product }: { product: PubTicketProduct }) {
  const { availability_synced_at: syncedAt, remaining, sale_status: status } = product;
  const hasStockStatus = status === 'available' || status === 'few_left' || status === 'sold_out';
  const stale = hasStockStatus && (!syncedAt || Date.now() - Date.parse(syncedAt) > 120_000);
  const price = new Intl.NumberFormat('sv-SE', { style: 'currency', currency: product.currency });
  const shop = pretixShopUrl(product.shop_url);

  return (
    <article className="glass-card p-6 flex flex-col gap-3">
      <div className="text-sm text-amber-400">{[product.category_name, product.badge].filter(Boolean).join(' · ')}</div>
      <h2 className="font-heading text-2xl font-bold text-white">{product.name}</h2>
      {product.description && <p className="whitespace-pre-line text-white/65">{product.description}</p>}
      <p className="font-semibold text-white">{price.format(product.default_price)}</p>
      <p className="text-sm text-amber-300">
        {SALE_LABELS[stale ? 'unknown' : status]}
        {!stale && remaining !== null && ` · ${remaining.toLocaleString('sv-SE')} kvar`}
      </p>
      {product.variations.length > 0 && (
        <ul className="space-y-2 border-t border-white/10 pt-3 text-sm text-white/65">
          {product.variations.map(variation => (
            <li key={variation.id}>
              {variation.name} · {price.format(variation.price ?? product.default_price)}
              {' · '}{SALE_LABELS[stale ? 'unknown' : variation.sale_status]}
              {!stale && variation.remaining !== null && ` · ${variation.remaining.toLocaleString('sv-SE')} kvar`}
            </li>
          ))}
        </ul>
      )}
      {shop && <a className="mt-auto text-sm text-amber-400 hover:underline" href={shop.href}>Visa i Pretix</a>}
    </article>
  );
}

function TicketRelease({ date, leadHours }: { date: string; leadHours: number }) {
  const { days, hours, minutes, seconds } = useCountdown(date);
  const untilRelease = Date.parse(date) - Date.now();
  if (untilRelease <= 0) return null;

  return (
    <div className="glass-card p-6 text-center">
      <h2 className="font-heading text-xl font-bold text-white">Biljettsläpp</h2>
      <p className="mt-2 text-white/65">
        <time dateTime={date}>{formatDate(date, { dateStyle: 'long', timeStyle: 'short' })}</time>
      </p>
      {untilRelease <= leadHours * 3_600_000 && (
        <p className="mt-3 font-semibold text-amber-400">
          {days} dagar · {hours} timmar · {minutes} minuter · {seconds} sekunder kvar
        </p>
      )}
    </div>
  );
}

export default function ShopPage() {
  const { event, data: products = [], loading, error } = useCurrentEventQuery(getTicketProducts, 20_000);
  const widgetUrl = pretixShopUrl(import.meta.env.VITE_PRETIX_SHOP_URL);
  const directUrl = widgetUrl ?? products.map(product => pretixShopUrl(product.shop_url)).find(Boolean);
  const now = Date.now();
  const nextRelease = products.flatMap(product => {
    if (product.sale_status !== 'not_started') return [];

    // Pretix öppnar produkten först när både förköpet och produktens eget tidsfönster har öppnat.
    const start = Math.max(Date.parse(product.presale_start ?? '') || 0, Date.parse(product.available_from ?? '') || 0);
    return start > now ? [{ start, leadHours: product.countdown_lead_hours }] : [];
  }).sort((a, b) => a.start - b.start)[0];
  const releaseDate = nextRelease ? new Date(nextRelease.start).toISOString()
    : !products.length ? event?.tickets_release_at : null;

  return (
    <>
      <PageHeader badge="Biljetter" title="Köp dina" highlight="biljetter" />
      <section className="section-pad">
        <div className="container-pad space-y-8">
          {releaseDate && <TicketRelease date={releaseDate} leadHours={nextRelease?.leadHours ?? 72} />}
          {loading && <p role="status" className="text-center text-white/60">Laddar biljetter …</p>}
          {error && <p role="alert" className="text-center text-white/60">Biljettinformationen kunde inte hämtas.</p>}
          {!loading && !error && !products.length && (
            <p className="text-center text-white/60">Inga biljetter har publicerats ännu.</p>
          )}
          {products.length > 0 && (
            <div className="grid gap-5 md:grid-cols-2 lg:grid-cols-3">
              {products.map(product => (
                <TicketCard key={`${product.pretix_event_id}-${product.pretix_item_id}`} product={product} />
              ))}
            </div>
          )}
          {directUrl ? (
            <section aria-label="Biljettshop" className="space-y-4">
              <p className="text-white/65">Aktuella priser och tillgänglighet visas i Pretix.</p>
              <a className="btn-primary" href={directUrl.href}>Öppna biljettshoppen direkt i Pretix</a>
              {widgetUrl && <PretixWidget shopUrl={widgetUrl} />}
            </section>
          ) : !loading && <p className="text-center text-white/60">Biljettshoppen är ännu inte tillgänglig.</p>}
        </div>
      </section>
    </>
  );
}
