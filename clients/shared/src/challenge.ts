import { fromBase64, readU32BE, readU64BE } from "./codec.js";

/**
 * Decoded Challengex puzzle fields.
 *
 * Wire format (big-endian, 25 bytes):
 *   version::8, difficulty::32, k::32, expires_at::64, nonce::64
 */
export interface Puzzle {
  version: number;
  difficulty: number;
  k: number;
  expiresAt: bigint;
  nonce: bigint;
}

/**
 * Decoded Challengex challenge.
 * Clients need the puzzle to solve PoW; MAC verification is server-side only.
 */
export interface Challenge {
  puzzle: Puzzle;
  /** Raw 25-byte puzzle bytes (used when passing to a WASM solver). */
  puzzleBytes: Uint8Array;
  /** Raw 16-byte MAC (opaque to clients). */
  mac: Uint8Array;
}

export const PUZZLE_SIZE = 25;
export const MAC_SIZE = 16;
export const CHALLENGE_SIZE = PUZZLE_SIZE + MAC_SIZE;

/**
 * Decode a Base64-encoded challenge into its puzzle fields.
 * Throws if the input is malformed or the wrong length.
 */
export function decodeChallenge(b64: string): Challenge {
  const bytes = fromBase64(b64);
  if (bytes.length !== CHALLENGE_SIZE) {
    throw new Error(
      `invalid challenge: expected ${CHALLENGE_SIZE} bytes, got ${bytes.length}`,
    );
  }
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const puzzle: Puzzle = {
    version: view.getUint8(0),
    difficulty: readU32BE(view, 1),
    k: readU32BE(view, 5),
    expiresAt: readU64BE(view, 9),
    nonce: readU64BE(view, 17),
  };
  return {
    puzzle,
    puzzleBytes: bytes.slice(0, PUZZLE_SIZE),
    mac: bytes.slice(PUZZLE_SIZE),
  };
}
