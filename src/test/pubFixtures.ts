import type { PubEvent, PubNews, PubSponsor, PubTicketProduct, PubTruck } from '@/lib/pub';

export const event: PubEvent = {
  id: 'event-2027', slug: 'aseda-2027', year: 2027, name: 'Åseda Truckmeet 2027', stage: 'announced',
  starts_at: '2027-07-02T13:00:00Z', ends_at: '2027-07-03T22:00:00Z', tickets_release_at: null, is_current: true,
};

export const sponsor: PubSponsor = {
  id: 'sponsor-1', event_id: event.id, name: 'Testpartner', slug: 'testpartner', website: 'https://partner.invalid/',
  description: 'En partner', logo_id: 'logo-1', tier_slug: 'lokal', tier_name: 'Lokala partners', tier_rank: 10, sort_order: 0,
};

export const logo = {
  id: 'logo-1', sponsorship_id: sponsor.id, event_id: event.id, public_path: 'test/logo.webp', public_mime: 'image/webp',
  width: 120, height: 60, alt_text: 'Testpartner logotyp', is_dark: false,
};

export const news: PubNews = {
  id: 'test-id', event_id: event.id, slug: 'testnyhet', title: 'Testnyhet', excerpt: 'Ingress',
  body: { text: 'Nyhetstext' }, image_id: null, published_at: '2027-01-01T10:00:00Z',
};

export const truck: PubTruck = {
  id: 'test-id', event_id: event.id, company: 'Testlastbil', driver_name: null, description: 'En lastbil',
  brand: 'Volvo', model: 'FH', year_model: 2020, main_image_url: null, truck_number: null, country: null,
  city: null, engine_type: null, engine_power: null, body_type: null, category: null, competition_class: null,
  instagram: null, facebook: null, website: null, photographer: null, area: null, reg_number: null,
};

export const ticket: PubTicketProduct = {
  event_id: event.id, pretix_event_id: 'pretix-2027', pretix_item_id: 1, name: 'Helgbiljett',
  description: 'Entré hela helgen', category_name: 'Entré', default_price: 350, currency: 'SEK', sort_order: 0,
  badge: null, max_per_order: null, shop_url: 'https://tickets.invalid/aseda/2027/', presale_start: null,
  presale_end: null, available_from: null, available_until: null, countdown_lead_hours: 72,
  sale_status: 'few_left', availability_synced_at: null, remaining: 3, variations: [],
};
