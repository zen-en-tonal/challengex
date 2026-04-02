/**
 * Base64 encode/decode compatible with Elixir's Base.encode64/decode64
 * (standard Base64 with padding, not URL-safe).
 */
export function toBase64(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  if (typeof btoa !== "undefined") return btoa(binary);
  return Buffer.from(bytes).toString("base64");
}

export function fromBase64(b64: string): Uint8Array {
  if (typeof atob !== "undefined") {
    return Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
  }
  return new Uint8Array(Buffer.from(b64, "base64"));
}

/** Read a big-endian unsigned 32-bit integer. */
export function readU32BE(view: DataView, offset: number): number {
  return view.getUint32(offset, false);
}

/** Read a big-endian unsigned 64-bit integer as BigInt. */
export function readU64BE(view: DataView, offset: number): bigint {
  const hi = view.getUint32(offset, false);
  const lo = view.getUint32(offset + 4, false);
  return (BigInt(hi) << 32n) | BigInt(lo);
}

/** Write a big-endian unsigned 64-bit integer from BigInt. */
export function writeU64BE(
  view: DataView,
  offset: number,
  value: bigint,
): void {
  view.setUint32(offset, Number(value >> 32n), false);
  view.setUint32(offset + 4, Number(value & 0xffffffffn), false);
}

/**
 * Interpret a byte array as a big-endian unsigned integer (BigInt).
 * Used to compare SHA-256 hashes against the PoW threshold.
 */
export function bytesToBigInt(bytes: Uint8Array): bigint {
  let result = 0n;
  for (let i = 0; i < bytes.length; i++) {
    result = (result << 8n) | BigInt(bytes[i]);
  }
  return result;
}
