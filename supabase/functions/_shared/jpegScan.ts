// Reads all of a JPEG's picture data without working out any pixels, to be sure it is whole and can
// be drawn. The server allows a request about two seconds of processor time; decoding the pixels
// as well took too much of it on a busy machine. No imports.

type Component = { id: number; blocks: number; quant: number };

/** For every possible next 16 bits: the code's length in the high byte, its symbol in the low. */
function huffmanTable(counts: Uint8Array, symbols: Uint8Array): Uint16Array | null {
  const table = new Uint16Array(65536);
  let code = 0;
  let next = 0;
  for (let length = 1; length <= 16; length += 1) {
    for (let i = 0; i < (counts[length - 1] ?? 0); i += 1) {
      const from = code << (16 - length);
      const to = (code + 1) << (16 - length);
      if (to > 65536) return null;
      table.fill((length << 8) | (symbols[next] ?? 0), from, to);
      next += 1;
      code += 1;
    }
    code <<= 1;
  }
  return table;
}

/**
 * True if every block of the picture is there and valid, false if not. Null for a kind of JPEG
 * this doesn't read (progressive, or in several scans), or with anything unusual after the picture. Expects bytes that stripJpeg accepts.
 */
export function readsToEnd(jpeg: Uint8Array): boolean | null {
  const u8 = (at: number) => jpeg[at] ?? 0;
  const u16 = (at: number) => (u8(at) << 8) | u8(at + 1);
  const quants = new Set<number>();
  const dc: (Uint16Array | undefined)[] = [];
  const ac: (Uint16Array | undefined)[] = [];
  let components: Component[] = [];
  let units = 0;
  let restartEvery = 0;

  for (let at = 2; at < jpeg.length; ) {
    while (u8(at + 1) === 0xff) at += 1;
    if (u8(at) !== 0xff) return false;
    const marker = u8(at + 1);
    const end = at + 2 + u16(at + 2);
    let p = at + 4;
    if (marker === 0xdb) {
      while (p < end) {
        const precision = u8(p) >> 4;
        // Only two precisions and four tables exist.
        if (precision > 1 || (u8(p) & 15) > 3) return false;
        quants.add(u8(p) & 15);
        p += precision ? 129 : 65;
      }
      if (p !== end) return false;
    } else if (marker === 0xc4) {
      while (p < end) {
        const counts = jpeg.subarray(p + 1, p + 17);
        const total = counts.reduce((sum, count) => sum + count, 0);
        if (p + 17 + total > end || u8(p) >> 4 > 1 || (u8(p) & 15) > 3) return false;
        const table = huffmanTable(counts, jpeg.subarray(p + 17, p + 17 + total));
        if (!table) return false;
        (u8(p) >> 4 ? ac : dc)[u8(p) & 15] = table;
        p += 17 + total;
      }
    } else if (marker === 0xdd) {
      if (end !== p + 2) return false;
      restartEvery = u16(p);
    } else if (marker === 0xc2) {
      return null;
    } else if (marker === 0xc0 || marker === 0xc1) {
      const count = u8(p + 5);
      if (components.length > 0) return null;
      if (u8(p) !== 8 || (count !== 1 && count !== 3) || end !== p + 6 + count * 3) return false;
      const sampling = Array.from({ length: count }, (_, i) => ({
        id: u8(p + 6 + i * 3), h: u8(p + 7 + i * 3) >> 4, v: u8(p + 7 + i * 3) & 15, quant: u8(p + 8 + i * 3),
      }));
      if (sampling.some(({ h, v }) => h < 1 || h > 4 || v < 1 || v > 4)) return false;
      // A picture with one component has one block to a unit, whatever its sampling says.
      const one = count === 1;
      const wide = 8 * (one ? 1 : Math.max(...sampling.map(({ h }) => h)));
      const high = 8 * (one ? 1 : Math.max(...sampling.map(({ v }) => v)));
      units = Math.ceil(u16(p + 3) / wide) * Math.ceil(u16(p + 1) / high);
      components = sampling.map(({ id, h, v, quant }) => ({ id, quant, blocks: one ? 1 : h * v }));
    } else if (marker === 0xda) {
      if (components.length === 0 || units === 0) return false;
      const count = u8(p);
      if (count !== components.length) return null;
      if (end !== p + 4 + count * 2) return false;
      // The settings every ordinary JPEG has: all 64 values, in one go.
      if (u8(end - 3) !== 0 || u8(end - 2) !== 63 || u8(end - 1) !== 0) return null;
      if (new Set(components.map(({ id }) => id)).size !== count) return null;
      const blocks: { dc: Uint16Array; ac: Uint16Array }[] = [];
      for (let i = 0; i < components.length; i += 1) {
        const component = components[i]?.id === u8(p + 1 + i * 2) ? components[i] : undefined;
        const tables = u8(p + 2 + i * 2);
        const d = dc[tables >> 4];
        const a = ac[tables & 15];
        if (!component || !quants.has(component.quant) || !d || !a) return false;
        for (let block = 0; block < component.blocks; block += 1) blocks.push({ dc: d, ac: a });
      }
      return readScan(jpeg, end, units, blocks, restartEvery);
    } else {
      return false;
    }
    at = end;
  }
  return false;
}

function readScan(
  jpeg: Uint8Array, start: number, units: number,
  blocks: { dc: Uint16Array; ac: Uint16Array }[], restartEvery: number,
): boolean | null {
  // The data up to the next marker, without the zero that follows each 0xff. Three spare bytes
  // let the last codes be looked up; reading into them is caught by `limit`.
  const data = new Uint8Array(jpeg.length - start + 3);
  let at = start;
  let left = units;
  let restart = 0;
  while (left > 0) {
    let size = 0;
    while (at < jpeg.length) {
      const byte = jpeg[at]!;
      if (byte === 0xff) {
        if (jpeg[at + 1] !== 0) break;
        at += 1;
      }
      data[size] = byte;
      size += 1;
      at += 1;
    }
    data.fill(0, size, size + 3);
    const limit = size * 8;
    const count = restartEvery > 0 ? Math.min(restartEvery, left) : left;
    let bit = 0;
    for (let unit = 0; unit < count; unit += 1) {
      for (let b = 0; b < blocks.length; b += 1) {
        const tables = blocks[b]!;
        let table = tables.dc;
        for (let k = 0; k < 64; ) {
          const byte = bit >> 3;
          const next = (((data[byte]! << 16) | (data[byte + 1]! << 8) | data[byte + 2]!) >> (8 - (bit & 7))) & 0xffff;
          const found = table[next]!;
          if (found === 0) return false;
          const symbol = found & 255;
          bit += (found >> 8) + (symbol & 15);
          if (bit > limit) return false;
          if (k === 0) {
            if (symbol > 11) return false;
            table = tables.ac;
            k = 1;
          } else if ((symbol & 15) === 0) {
            if (symbol !== 0xf0) break;
            k += 16;
          } else {
            k += (symbol >> 4) + 1;
            if (k > 64) return false;
          }
        }
      }
    }
    left -= count;
    // At most the padding of the last byte may be left over.
    if (limit - bit >= 8) return null;
    while (jpeg[at + 1] === 0xff) at += 1;
    if (left === 0) return jpeg[at + 1] === 0xd9 && at + 2 === jpeg.length ? true : null;
    if (jpeg[at + 1] !== 0xd0 + (restart & 7)) return false;
    restart += 1;
    at += 2;
  }
  return false;
}
