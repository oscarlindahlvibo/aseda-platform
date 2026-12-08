import { useState, useEffect } from 'react';

interface TimeLeft {
  days: number;
  hours: number;
  minutes: number;
  seconds: number;
}

function calc(target: number, now: number): TimeLeft {
  const seconds = Number.isFinite(target) ? Math.max(0, Math.ceil((target - now) / 1000)) : 0;
  return {
    days: Math.floor(seconds / 86400),
    hours: Math.floor((seconds / 3600) % 24),
    minutes: Math.floor((seconds / 60) % 60),
    seconds: seconds % 60,
  };
}

export function useCountdown(targetDate: string | null): TimeLeft {
  const target = targetDate ? Date.parse(targetDate) : NaN;
  const [now, setNow] = useState(Date.now);

  useEffect(() => {
    if (!Number.isFinite(target) || target <= Date.now()) return;

    const interval = setInterval(() => {
      const current = Date.now();
      setNow(current);
      if (current >= target) clearInterval(interval);
    }, 1000);
    return () => clearInterval(interval);
  }, [target]);

  return calc(target, Math.max(now, Date.now()));
}
