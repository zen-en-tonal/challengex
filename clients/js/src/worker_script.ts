/**
 * Worker script for offloading PoW solving off the main thread.
 *
 * Message protocol:
 *   Incoming: { challengeB64: string, startAt?: string, maxIterations?: number }
 *   Outgoing (success): { ok: true, solutionB64: string, solutions: string[] }
 *   Outgoing (error):   { ok: false, error: string }
 *
 * `startAt` and `solutions` values use string-serialised BigInt to avoid
 * JSON's lack of native bigint support.
 */
import { solveChallenge } from "./solver_wasm.js";

type WorkerRequest = {
  challengeB64: string;
  startAt?: string;
  maxIterations?: number;
};

self.onmessage = async (event: MessageEvent<WorkerRequest>) => {
  const { challengeB64, startAt, maxIterations } = event.data;
  try {
    const result = await solveChallenge(challengeB64, {
      startAt: startAt !== undefined ? BigInt(startAt) : undefined,
      maxIterations,
    });
    self.postMessage({
      ok: true,
      solutionB64: result.solutionB64,
      solutions: result.solutions.map(String),
    });
  } catch (err) {
    self.postMessage({
      ok: false,
      error: err instanceof Error ? err.message : String(err),
    });
  }
};
