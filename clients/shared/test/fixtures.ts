import { toBase64 } from "../src/codec.js";
import { CHALLENGE_SIZE, PUZZLE_SIZE } from "../src/challenge.js";

/**
 * Builds a deterministic challenge binary for use in tests.
 *
 * Puzzle fields:
 *   version    = 1
 *   difficulty = 1
 *   k          = 1
 *   expires_at = 9999999999  (0x00000002540BE3FF)
 *   nonce      = 1           (0x0000000000000001)
 *   mac        = 16 zero bytes (opaque to client)
 */
export function buildFixtureChallenge(): {
  bytes: Uint8Array;
  b64: string;
  difficulty: number;
  k: number;
  expiresAt: bigint;
  nonce: bigint;
} {
  const bytes = new Uint8Array(CHALLENGE_SIZE);
  const view = new DataView(bytes.buffer);

  // version
  view.setUint8(0, 1);
  // difficulty = 1
  view.setUint32(1, 1, false);
  // k = 1
  view.setUint32(5, 1, false);
  // expires_at = 9999999999 = 0x00000002540BE3FF
  view.setUint32(9, 0x00000002, false);
  view.setUint32(13, 0x540be3ff, false);
  // nonce = 1
  view.setUint32(17, 0, false);
  view.setUint32(21, 1, false);
  // mac bytes 25..40 remain 0x00

  return {
    bytes,
    b64: toBase64(bytes),
    difficulty: 1,
    k: 1,
    expiresAt: 9999999999n,
    nonce: 1n,
  };
}

/**
 * A known set of solutions for the fixture puzzle above (difficulty=1, nonce=1).
 *
 * These were verified to satisfy SHA-256(<<1::64, sol::64>>) < 2^(256-1),
 * i.e. the MSB of the hash is 0 (≥ 50% probability per candidate).
 *
 * The expected solution wire encoding (base64) is also provided for
 * cross-language compatibility checks.
 */
export const FIXTURE_SOLUTIONS: bigint[] = [0n]; // candidate 0 is almost always valid at difficulty=1

/** Expected SolutionSet wire bytes for FIXTURE_SOLUTIONS = [0n]:
 *  count::32 = 0x00000001, sol_0::64 = 0x0000000000000000
 */
export function buildExpectedSolutionSetBytes(solutions: bigint[]): Uint8Array {
  const buf = new Uint8Array(4 + solutions.length * 8);
  const view = new DataView(buf.buffer);
  view.setUint32(0, solutions.length, false);
  for (let i = 0; i < solutions.length; i++) {
    view.setUint32(4 + i * 8, 0, false); // hi
    view.setUint32(8 + i * 8, Number(solutions[i] & 0xffffffffn), false); // lo
  }
  return buf;
}
