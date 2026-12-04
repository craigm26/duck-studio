import { describe, expect, it } from 'vitest';
import { isAllowedLocalURL } from '../src/lib/empathy';

describe('empathy sidecar URL guard', () => {
  it('allows loopback, LAN, and https endpoints', () => {
    expect(isAllowedLocalURL('http://127.0.0.1:8772')).toBe(true);
    expect(isAllowedLocalURL('http://localhost:8772')).toBe(true);
    expect(isAllowedLocalURL('http://192.168.1.42:8772')).toBe(true);
    expect(isAllowedLocalURL('http://100.122.199.6:8772')).toBe(true);
    expect(isAllowedLocalURL('http://mybox.local:8772')).toBe(true);
    expect(isAllowedLocalURL('https://empathy.example.com')).toBe(true);
  });

  it('rejects plain http on public hosts and non-http schemes', () => {
    expect(isAllowedLocalURL('http://example.com:8772')).toBe(false);
    expect(isAllowedLocalURL('ftp://127.0.0.1:8772')).toBe(false);
    expect(isAllowedLocalURL('not-a-url')).toBe(false);
  });
});
