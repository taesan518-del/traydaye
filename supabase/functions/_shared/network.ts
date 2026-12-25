// Which network a request came from, for join's limit on code emails. No imports, so Jest can test it.

/**
 * The address the gateway saw, or 'unknown'. Cloudflare, in front of the hosted project, sets
 * cf-connecting-ip itself, and the local gateway sets x-real-ip. Of x-forwarded-for only the last
 * entry is the gateway's: a client can write the others. For IPv6 it is the network's /64, because
 * one phone can use any address in it.
 */
export function networkOf(header: (name: string) => string | null): string {
  const address =
    header('cf-connecting-ip')?.trim() || header('x-real-ip')?.trim() || header('x-forwarded-for')?.split(',').pop()?.trim();
  if (!address) return 'unknown';
  const plain = address.toLowerCase();
  if (!plain.includes(':')) return plain;
  const mapped = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/.exec(plain);
  if (mapped) return mapped[1];

  const [start, end] = plain.split('::');
  const before = start ? start.split(':') : [];
  const after = end ? end.split(':') : [];
  const middle = end === undefined ? [] : Array<string>(Math.max(0, 8 - before.length - after.length)).fill('0');
  return `${[...before, ...middle, ...after].slice(0, 4).map((part) => part.replace(/^0+(?=.)/, '')).join(':')}::/64`;
}
