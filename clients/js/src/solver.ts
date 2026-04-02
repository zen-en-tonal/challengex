import { sha256 } from "@noble/hashes/sha256";
import {
  bytesToBigInt,
  decodeChallenge,
  encodeSolutionSetBase64,
} from "@challengex/shared";
import type { Challenge, Puzzle } from "@challengex/shared";

export type { Challenge, Puzzle };

const MAX_ITERS = 2 ** 32 - 1;

/**
 * Returns true if the SHA-256 of `<<nonce::64, solution::64>>` has
 * `difficulty` leading zero bits (the Challengex PoW condition).
 */
export function isValidSolution(
  nonce: bigint,
  solution: bigint,
  difficulty: number,
): boolean {
  const buf = new Uint8Array(16);
  const view = new DataView(buf.buffer);
  view.setUint32(0, Number(nonce >> 32n), false);
  view.setUint32(4, Number(nonce & 0xffffffffn), false);
  view.setUint32(8, Number(solution >> 32n), false);
  view.setUint32(12, Number(solution & 0xffffffffn), false);
  const hash = sha256(buf);
  const hashInt = bytesToBigInt(hash);
  const threshold = 1n << BigInt(256 - difficulty);
  return hashInt < threshold;
}

/**
 * Find `k` distinct solutions for a puzzle by brute-force search starting
 * at `startAt` (default 0).
 *
 * Returns an array of `k` solutions. Throws if no solutions are found
 * within `maxIterations` attempts.
 */
export function solvePuzzle(
  puzzle: Puzzle,
  opts?: { startAt?: bigint; maxIterations?: number },
): bigint[] {
  const { nonce, difficulty, k } = puzzle;
  const start = opts?.startAt ?? 0n;
  const maxIter = opts?.maxIterations ?? MAX_ITERS;
  const solutions: bigint[] = [];
  let candidate = start;
  let iters = 0;

  while (solutions.length < k) {
    if (iters >= maxIter) {
      throw new Error(
        `solver exhausted ${maxIter} iterations without finding ${k} solutions`,
      );
    }
    if (isValidSolution(nonce, candidate, difficulty)) {
      solutions.push(candidate);
    }
    candidate++;
    iters++;
  }

  return solutions;
}

export interface SolveResult {
  puzzle: Puzzle;
  solutions: bigint[];
  solutionB64: string;
}

/**
 * Decode a Base64 challenge and solve it, returning the puzzle, solutions,
 * and the Base64-encoded solution set ready to send as `x-solution`.
 */
export async function solveChallenge(
  challengeB64: string,
  opts?: { startAt?: bigint; maxIterations?: number },
): Promise<SolveResult> {
  const { puzzle } = decodeChallenge(challengeB64);
  const solutions = solvePuzzle(puzzle, opts);
  return {
    puzzle,
    solutions,
    solutionB64: encodeSolutionSetBase64(solutions),
  };
}
