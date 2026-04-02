/**
 * High-level client that drives a Web Worker to solve PoW challenges.
 *
 * Usage:
 *   const client = new WorkerSolverClient(new URL("./worker_script.js", import.meta.url));
 *   const { solutionB64 } = await client.solve(challengeB64);
 *   client.terminate();
 */
export class WorkerSolverClient {
  private worker: Worker;

  constructor(workerUrl: URL | string) {
    this.worker = new Worker(workerUrl, { type: "module" });
  }

  solve(
    challengeB64: string,
    opts?: { startAt?: bigint; maxIterations?: number },
  ): Promise<{ solutionB64: string; solutions: bigint[] }> {
    return new Promise((resolve, reject) => {
      const onMessage = (event: MessageEvent) => {
        this.worker.removeEventListener("message", onMessage);
        this.worker.removeEventListener("error", onError);
        if (event.data.ok) {
          resolve({
            solutionB64: event.data.solutionB64,
            solutions: (event.data.solutions as string[]).map(BigInt),
          });
        } else {
          reject(new Error(event.data.error));
        }
      };
      const onError = (event: ErrorEvent) => {
        this.worker.removeEventListener("message", onMessage);
        this.worker.removeEventListener("error", onError);
        reject(new Error(event.message));
      };
      this.worker.addEventListener("message", onMessage);
      this.worker.addEventListener("error", onError);
      this.worker.postMessage({
        challengeB64,
        startAt: opts?.startAt !== undefined ? String(opts.startAt) : undefined,
        maxIterations: opts?.maxIterations,
      });
    });
  }

  terminate(): void {
    this.worker.terminate();
  }
}
