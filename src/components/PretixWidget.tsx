export function pretixShopUrl(value: string | null | undefined) {
  try {
    const url = new URL(value ?? '');
    if (url.protocol === 'https:' && !url.username && !url.password && !url.search && !url.hash) {
      url.pathname = `${url.pathname.replace(/\/+$/, '')}/`;
      return url;
    }
  } catch {
    // En ogiltig adress ska inte laddas i widgeten.
  }
  return null;
}

function escapeAttribute(value: string) {
  return value.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
}

export default function PretixWidget({ shopUrl }: { shopUrl: URL }) {
  // Widgeten får ett nytt dokument vid varje besök på den lazy-laddade rutten.
  const shop = escapeAttribute(shopUrl.href);
  const assets = escapeAttribute(new URL('/widget/', shopUrl).href);
  const document = `<!doctype html>
<html lang="sv">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <link rel="stylesheet" href="${assets}v1.css">
    <script defer src="${assets}v1.sv.js"></script>
    <title>Pretix biljettshop</title>
  </head>
  <body><pretix-widget event="${shop}"></pretix-widget></body>
</html>`;

  return (
    <iframe
      title="Pretix biljettshop"
      srcDoc={document}
      loading="lazy"
      allow="payment"
      className="h-[36rem] w-full rounded-xl bg-white"
    />
  );
}
