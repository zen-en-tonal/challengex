import { toBase64, writeU64BE } from "./codec.js";

/**
 * Encode a list of uint64 solutions into the Challengex SolutionSet wire format.
 *
 * Wire format (big-endian):
 *   count::32, sol_0::64, sol_1::64, ...
 */
export function encodeSolutionSet(solutions: bigint[]): Uint8Array {
  const buf = new ArrayBuffer(4 + solutions.length * 8);
  const view = new DataView(buf);
  view.setUint32(0, solutions.length, false);
  for (let i = 0; i < solutions.length; i++) {
    writeU64BE(view, 4 + i * 8, solutions[i]);
  }
  return new Uint8Array(buf);
}

/** Encode solutions to SolutionSet wire format and Base64-encode the result. */
export function encodeSolutionSetBase64(solutions: bigint[]): string {
  return toBase64(encodeSolutionSet(solutions));
}
