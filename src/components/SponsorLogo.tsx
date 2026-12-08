import { useState } from 'react';
import type { SponsorWithLogo } from '@/lib/pub';

export default function SponsorLogo({ name, logo }: { name: string; logo: SponsorWithLogo['logo'] }) {
  const [failedUrl, setFailedUrl] = useState<string>();

  if (logo && logo.url !== failedUrl) {
    return (
      <img
        src={logo.url}
        alt={logo.alt_text || name}
        width={logo.width}
        height={logo.height}
        className="h-16 w-auto object-contain"
        loading="lazy"
        onError={() => setFailedUrl(logo.url)}
      />
    );
  }

  return <span className="font-heading font-bold text-ink-900 text-lg">{name}</span>;
}
