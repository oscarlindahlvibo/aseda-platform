import { createWebhookHandler } from './handler.ts';
import { importSigningKey } from './signature.ts';

const signingSecret = Deno.env.get('PRETIX_WEBHOOK_SECRET');
const supabaseUrl = Deno.env.get('SUPABASE_URL');
const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

if (!signingSecret || !supabaseUrl || !serviceKey) {
  throw new Error('Webhookens miljökonfiguration saknas');
}

const inbox = new URL(
  '/rest/v1/rpc/integration_ingest_pretix_webhook',
  supabaseUrl,
);
Deno.serve(
  createWebhookHandler(
    importSigningKey(signingSecret),
    async (delivery, signedAt) => {
      const response = await fetch(inbox, {
        method: 'POST',
        headers: {
          apikey: serviceKey,
          Authorization: `Bearer ${serviceKey}`,
          'Content-Profile': 'ticketing',
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ p_payload: delivery, p_signed_at: signedAt }),
        signal: AbortSignal.timeout(5000),
      });
      if (!response.ok) throw new Error('Webhooken kunde inte sparas');
      return await response.json();
    },
  ),
);
