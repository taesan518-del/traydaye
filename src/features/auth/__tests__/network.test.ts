import { networkOf } from '../../../../supabase/functions/_shared/network';

const from = (headers: Record<string, string>) => networkOf((name) => headers[name] ?? null);

it.each([
  ['Cloudflare, before anything else', { 'cf-connecting-ip': '203.0.113.7', 'x-real-ip': '10.0.0.1', 'x-forwarded-for': '1.1.1.1' }, '203.0.113.7'],
  ['the local gateway', { 'x-real-ip': ' 203.0.113.7 ', 'x-forwarded-for': '1.1.1.1' }, '203.0.113.7'],
  ['the last forwarded entry, because a client can write the others', { 'x-forwarded-for': '1.1.1.1, 203.0.113.7' }, '203.0.113.7'],
  ['nobody, when there is no address', {}, 'unknown'],
  ['nobody, when it is empty', { 'x-forwarded-for': '' }, 'unknown'],
])('takes the network from %s', (_from, headers, network) => {
  expect(from(headers)).toBe(network);
});

it('treats every IPv6 address of one network alike, however it is written', () => {
  const network = '2001:db8:0:12::/64';
  for (const ip of ['2001:db8:0:12::1', '2001:DB8::12:0:0:0:1', '2001:0db8:0000:0012:aaaa:bbbb:cccc:dddd']) {
    expect(from({ 'x-real-ip': ip })).toBe(network);
  }
  expect(from({ 'x-real-ip': '2001:db8:0:13::1' })).not.toBe(network);
  expect(from({ 'x-real-ip': '::1' })).toBe('0:0:0:0::/64');
});

it('reads an IPv4 address written as IPv6', () => {
  expect(from({ 'x-real-ip': '::ffff:203.0.113.7' })).toBe('203.0.113.7');
});
