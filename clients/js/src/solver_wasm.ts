/**
 * WASM-accelerated solver with TypeScript fallback.
 *
 * Exports the same `solveChallenge` API as solver.ts. On first call, the
 * WASM module is initialised from the inlined binary (embedded by esbuild via
 * --loader:.wasm=binary). If WASM initialisation or solving fails for any
 * reason, the pure-TypeScript implementation is used transparently.
 */
import type { SolveResult } from "./solver.js";
import { solveChallenge as solveChallengeJS } from "./solver.js";
import { decodeChallenge, encodeSolutionSetBase64 } from "@challengex/shared";
import type { Puzzle } from "@challengex/shared";

// Resolved at esbuild bundle time — inlined as a Uint8Array via
// --loader:.wasm=binary.
// @ts-ignore: .wasm imports are handled by esbuild, not tsc
import wasmBytes from "challengex-solver-wasm/challengex_solver_wasm_bg.wasm";
import wasmInit, { solve_puzzle } from "challengex-solver-wasm";

export type { SolveResult };

let wasmInitPromise: Promise<void> | null = null;

function ensureWasm(): Promise<void> {
  if (!wasmInitPromise) {
    wasmInitPromise = wasmInit(wasmBytes as BufferSource).then(
      () => undefined,
      (err) => {
        // Allow a retry on next call by resetting the promise.
        wasmInitPromise = null;
        throw err;
      },
    );
  }
  return wasmInitPromise;
}

/**
 * Decode a Base64 challenge and solve it using the WASM solver, falling back
 * to the TypeScript solver if WASM is unavailable.
 */
export async function solveChallenge(
  challengeB64: string,
  opts?: { startAt?: bigint; maxIterations?: number },
): Promise<SolveResult> {
  try {
    await ensureWasm();
    return solveChallengeWithWasm(challengeB64, opts?.maxIterations);
  } catch {
    return solveChallengeJS(challengeB64, opts);
  }
}

function solveChallengeWithWasm(
  challengeB64: string,
  maxIterations?: number,
): SolveResult {
  const { puzzle, puzzleBytes } = decodeChallenge(challengeB64);
  const maxIter = maxIterations ?? 0xffffffff;

  const resultBytes = solve_puzzle(puzzleBytes, maxIter);
  if (!resultBytes) {
    throw new Error(
      "WASM solver exhausted iterations without finding solutions",
    );
  }

  const solutions = decodeSolutionSetBytes(resultBytes);
  return {
    puzzle,
    solutions,
    solutionB64: encodeSolutionSetBase64(solutions),
  };
}

/**
 * Decode SolutionSet wire bytes produced by the WASM solver.
 *
 * Wire format (big-endian): count::32, sol_0::64, sol_1::64, ...
 */
function decodeSolutionSetBytes(bytes: Uint8Array): bigint[] {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const count = view.getUint32(0, false);
  const solutions: bigint[] = [];
  for (let i = 0; i < count; i++) {
    const hi = BigInt(view.getUint32(4 + i * 8, false));
    const lo = BigInt(view.getUint32(8 + i * 8, false));
    solutions.push((hi << 32n) | lo);
  }
  return solutions;
}

// Re-export Puzzle type so callers can use solver_wasm.ts as a drop-in
// for solver.ts.
export type { Puzzle };
