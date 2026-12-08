import { supabase } from '@/lib/supabase';

export type PubEvent = {
  id: string;
  slug: string;
  year: number;
  name: string;
  stage: 'draft' | 'announced' | 'tickets_coming' | 'tickets_on_sale' | 'event_week' | 'live' | 'finished';
  starts_at: string;
  ends_at: string;
  tickets_release_at: string | null;
  is_current: boolean;
};

type Json = string | number | boolean | null | Json[] | { [key: string]: Json };

export type PubNews = {
  id: string;
  event_id: string | null;
  slug: string;
  title: string;
  excerpt: string;
  body: Json;
  image_id: string | null;
  published_at: string | null;
};

export type PubSponsor = {
  id: string;
  event_id: string;
  name: string;
  slug: string;
  website: string | null;
  description: string | null;
  logo_id: string | null;
  tier_slug: string | null;
  tier_name: string | null;
  tier_rank: number | null;
  sort_order: number;
};

type PubSponsorLogo = {
  sponsorship_id: string;
  event_id: string;
  id: string;
  public_path: string;
  public_mime: string;
  width: number;
  height: number;
  alt_text: string | null;
  is_dark: boolean;
};

export type SponsorWithLogo = PubSponsor & { logo: (PubSponsorLogo & { url: string }) | null };

export type SaleStatus = 'not_started' | 'not_live' | 'ended' | 'available' | 'few_left' | 'unknown' | 'sold_out';

export type PubTicketAvailability = {
  event_id: string;
  pretix_event_id: string;
  pretix_item_id: number;
  sale_status: SaleStatus;
  availability_synced_at: string | null;
  remaining: number | null;
};

export type PubTicketProduct = PubTicketAvailability & {
  name: string;
  description: string | null;
  category_name: string | null;
  default_price: number;
  currency: string;
  sort_order: number;
  badge: string | null;
  max_per_order: number | null;
  shop_url: string | null;
  presale_start: string | null;
  presale_end: string | null;
  available_from: string | null;
  available_until: string | null;
  countdown_lead_hours: number;
  variations: { id: number; name: string; price: number | null; sale_status: SaleStatus; remaining: number | null }[];
};

export type PubTruck = {
  id: string;
  event_id: string;
  truck_number: string | null;
  company: string | null;
  driver_name: string | null;
  country: string | null;
  city: string | null;
  brand: string | null;
  model: string | null;
  year_model: number | null;
  engine_type: string | null;
  engine_power: string | null;
  body_type: string | null;
  category: string | null;
  competition_class: string | null;
  description: string | null;
  instagram: string | null;
  facebook: string | null;
  website: string | null;
  photographer: string | null;
  area: string | null;
  reg_number: string | null;
  main_image_url: string | null;
};

function pub() {
  return supabase.schema('pub');
}

function read<T>({ data, error }: { data: T; error: { message: string } | null }): T {
  if (error) throw new Error(error.message);
  return data;
}

export function isSupabaseConfigured() {
  return Boolean(import.meta.env.VITE_SUPABASE_URL && import.meta.env.VITE_SUPABASE_ANON_KEY);
}

export async function getCurrentEvent() {
  if (!isSupabaseConfigured()) return null;

  return read(await pub().from('events').select('*').eq('is_current', true).maybeSingle<PubEvent>());
}

export async function getNews(eventId: string) {
  const query = pub().from('news').select('*');
  const scope = eventId ? query.or(`event_id.eq.${eventId},event_id.is.null`) : query.is('event_id', null);
  return read(await scope.order('published_at', { ascending: false, nullsFirst: false }).order('id')
    .overrideTypes<PubNews[], { merge: false }>()) ?? [];
}

export async function getNewsArticle(id: string) {
  if (!isSupabaseConfigured()) return null;

  return read(await pub().from('news').select('*').eq('id', id).maybeSingle<PubNews>());
}

export async function getSponsors(eventId: string): Promise<SponsorWithLogo[]> {
  const sponsors = read(await pub().from('sponsors').select('*').eq('event_id', eventId)
    .order('tier_rank', { nullsFirst: false }).order('sort_order').order('name').order('id')
    .overrideTypes<PubSponsor[], { merge: false }>()) ?? [];

  if (!sponsors.some(sponsor => sponsor.logo_id)) return sponsors.map(sponsor => ({ ...sponsor, logo: null }));

  const logos = read(await pub().from('sponsor_logos').select('*').eq('event_id', eventId).eq('is_dark', false)
    .overrideTypes<PubSponsorLogo[], { merge: false }>()) ?? [];
  const byId = new Map(logos.map(logo => [logo.id, logo]));

  return sponsors.map(sponsor => {
    const logo = sponsor.logo_id ? byId.get(sponsor.logo_id) : undefined;
    if (!logo || logo.sponsorship_id !== sponsor.id) return { ...sponsor, logo: null };

    const { data } = supabase.storage.from('sponsor-public').getPublicUrl(logo.public_path);
    return { ...sponsor, logo: { ...logo, url: data.publicUrl } };
  });
}

// Produktvyn innehåller även kolumnerna i ticket_availability. En läsning ger samma ögonblicksbild.
export async function getTicketProducts(eventId: string) {
  return read(await pub().from('ticket_products').select('*').eq('event_id', eventId)
    .order('sort_order').order('pretix_event_id').order('pretix_item_id')
    .overrideTypes<PubTicketProduct[], { merge: false }>()) ?? [];
}

export async function getTrucks(eventId: string) {
  return read(await pub().from('trucks').select('*').eq('event_id', eventId)
    .order('truck_number', { nullsFirst: false }).order('id')
    .overrideTypes<PubTruck[], { merge: false }>()) ?? [];
}

export async function getTruck(id: string) {
  if (!isSupabaseConfigured()) return null;

  return read(await pub().from('trucks').select('*').eq('id', id).maybeSingle<PubTruck>());
}
