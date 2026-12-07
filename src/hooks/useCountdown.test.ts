import { act, renderHook } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { useCountdown } from './useCountdown';

describe('useCountdown', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2027-07-01T10:00:00Z'));
  });

  it('delar upp återstående tid i dagar, timmar, minuter och sekunder', () => {
    const { result } = renderHook(() => useCountdown('2027-07-02T12:03:04Z'));
    expect(result.current).toEqual({ days: 1, hours: 2, minutes: 3, seconds: 4 });
    act(() => vi.advanceTimersByTime(1000));
    expect(result.current.seconds).toBe(3);
  });

  it.each(['2027-07-01T09:00:00Z', '2027-07-01T10:00:00Z'])('stannar på noll för %s', target => {
    const { result } = renderHook(() => useCountdown(target));
    act(() => vi.advanceTimersByTime(2000));
    expect(result.current).toEqual({ days: 0, hours: 0, minutes: 0, seconds: 0 });
  });

  it('räknar ned till noll och blir aldrig negativ', () => {
    const { result } = renderHook(() => useCountdown('2027-07-01T10:00:01Z'));
    expect(result.current.seconds).toBe(1);
    act(() => vi.advanceTimersByTime(3000));
    expect(result.current).toEqual({ days: 0, hours: 0, minutes: 0, seconds: 0 });
  });

  it('byter mål och städar intervallen vid avmontering', () => {
    const { result, rerender, unmount } = renderHook(({ target }) => useCountdown(target), {
      initialProps: { target: '2027-07-01T11:00:00Z' },
    });
    rerender({ target: '2027-07-03T10:00:00Z' });
    expect(vi.getTimerCount()).toBe(1);
    act(() => vi.advanceTimersByTime(1000));
    expect(result.current).toEqual({ days: 1, hours: 23, minutes: 59, seconds: 59 });
    unmount();
    expect(vi.getTimerCount()).toBe(0);
  });
});
