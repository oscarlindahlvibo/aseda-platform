export const SITE_CONFIG = {
  eventName: 'Åseda Truckmeet',
  edition: 'Nästa kapitel',
  location: 'Åseda Folkets park',
  address: 'Åseda, Uppvidinge Kommun, Sverige',
  organization: 'Truckmeet i syd ideell förening',
  orgAddress: 'Ekängsvägen 2',
  orgZip: '577 71 Virserum',
  orgPhone: '0495-76 60 60',
  contactEmail: 'kontakt@asedatruckmeet.se',
} as const;

export const RULES = [
  { title: 'Öppettider', content: 'Fredag: kl. 14:00–20:00 | Lördag: kl. 08:00–09:00 (inpassering) | Stängs 01:00 varje natt.' },
  { title: 'Inpassering', content: 'Alla fordon måste vara inpasserade inom angivna tider. För sent ankomna ekipage hänvisas till extern parkering.' },
  { title: 'Alkohol & droger', content: 'Föräldrafritt område. Ingen medtagad alkohol. Försäljning sker i anordnarens barer. Nolltolerans mot droger.' },
  { title: 'Husdjur', content: 'Husdjur är inte tillåtna på evenemangsområdet av säkerhetsskäl.' },
  { title: 'Boende', content: 'Camping finns i anslutning till området. Boka campingtillägg via biljettshoppen. Begränsat antal platser.' },
  { title: 'Truck-show & tävling', content: 'Anmälan till truck-show görs i butiken. Röstning om årets finaste lastbil sker på plats under lördagen.' },
] as const;
