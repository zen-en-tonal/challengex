import { solveChallenge } from "./solver.js";

const CHALLENGE_HEADER = "x-challenge";
const SOLUTION_HEADER = "x-solution";
const RECEIPT_HEADER = "x-challengex-receipt";

export interface FetchWithPowOptions {
  /** Maximum number of PoW retries (default: 3). */
  maxRetries?: number;
  /** Solver options forwarded to solveChallenge. */
  solverOpts?: { startAt?: bigint; maxIterations?: number };
}

/**
 * Stateful client that caches receipts and re-uses them on subsequent requests.
 *
 * Example:
 *   const client = new ChallengeClient();
 *   const res = await client.fetch("https://example.com/api");
 */
export class ChallengeClient {
  private receipt: string | null = null;

  async fetch(
    input: RequestInfo | URL,
    init?: RequestInit,
    opts?: FetchWithPowOptions,
  ): Promise<Response> {
    return fetchWithPow(fetch, input, init, {
      ...opts,
      receipt: this.receipt ?? undefined,
      onReceipt: (r) => {
        this.receipt = r;
      },
    });
  }

  clearReceipt(): void {
    this.receipt = null;
  }
}

interface InternalOpts extends FetchWithPowOptions {
  receipt?: string;
  onReceipt?: (receipt: string) => void;
}

/**
 * Stateless fetch wrapper that transparently handles Challengex PoW gates.
 *
 * Flow:
 *   1. Attach receipt header if available.
 *   2. Send request.
 *   3. On 401 + x-challenge header, solve PoW, retry with x-solution.
 *   4. Capture x-challengex-receipt from the response.
 */
export async function fetchWithPow(
  fetchFn: typeof fetch,
  input: RequestInfo | URL,
  init?: RequestInit,
  opts?: InternalOpts,
): Promise<Response> {
  const maxRetries = opts?.maxRetries ?? 3;
  let receipt = opts?.receipt;

  for (let attempt = 0; attempt <= maxRetries; attempt++) {
    const headers = new Headers(init?.headers);
    if (receipt) {
      headers.set(RECEIPT_HEADER, receipt);
    }

    const response = await fetchFn(input, { ...init, headers });

    const newReceipt = response.headers.get(RECEIPT_HEADER);
    if (newReceipt) {
      receipt = newReceipt;
      opts?.onReceipt?.(newReceipt);
    }

    if (response.status !== 401) {
      return response;
    }

    const challengeB64 = response.headers.get(CHALLENGE_HEADER);
    if (!challengeB64) {
      return response;
    }

    if (attempt >= maxRetries) {
      return response;
    }

    const { solutionB64 } = await solveChallenge(
      challengeB64,
      opts?.solverOpts,
    );
    init = {
      ...init,
      headers: Object.fromEntries(
        new Headers({
          ...Object.fromEntries(new Headers(init?.headers)),
          [CHALLENGE_HEADER]: challengeB64,
          [SOLUTION_HEADER]: solutionB64,
        }),
      ),
    };
  }

  throw new Error("fetchWithPow: exceeded max retries");
}
