import { describe, it, expect } from "vitest";
import { isValidSolution, solvePuzzle, solveChallenge } from "../src/solver.js";
import { buildFixtureChallenge } from "../../shared/test/fixtures.js";
import { toBase64 } from "../../shared/src/codec.js";

describe("isValidSolution", () => {
  it("accepts a solution that produces a hash below the threshold", () => {
    // difficulty=1 means the MSB of the 256-bit hash must be 0.
    // nonce=1, solution=0 produces SHA256(<<1,0,0,0,0,0,0,0, 0,...,0>>) -- check it at runtime
    const nonce = 1n;
    let found: bigint | null = null;
    for (let s = 0n; s < 1000n; s++) {
      if (isValidSolution(nonce, s, 1)) {
        found = s;
        break;
      }
    }
    expect(found).not.toBeNull();
  });

  it("rejects candidate 0 for an impossibly high difficulty", () => {
    // difficulty=256 means hash must be 0, which never happens
    expect(isValidSolution(0n, 0n, 256)).toBe(false);
  });

  it("handles max nonce / max solution without throwing", () => {
    const maxVal = 18446744073709551615n;
    expect(() => isValidSolution(maxVal, maxVal, 1)).not.toThrow();
  });
});

describe("solvePuzzle", () => {
  it("finds k=1 solution for difficulty=1", () => {
    const solutions = solvePuzzle({ version: 1, difficulty: 1, k: 1, expiresAt: 9999999999n, nonce: 1n });
    expect(solutions).toHaveLength(1);
    expect(isValidSolution(1n, solutions[0], 1)).toBe(true);
  });

  it("finds k=3 solutions for difficulty=1", () => {
    const solutions = solvePuzzle({ version: 1, difficulty: 1, k: 3, expiresAt: 9999999999n, nonce: 1n });
    expect(solutions).toHaveLength(3);
    for (const sol of solutions) {
      expect(isValidSolution(1n, sol, 1)).toBe(true);
    }
  });

  it("throws when max iterations exceeded", () => {
    // difficulty=256 is unsolvable; limit iterations to 1
    expect(() =>
      solvePuzzle(
        { version: 1, difficulty: 256, k: 1, expiresAt: 9999999999n, nonce: 0n },
        { maxIterations: 1 },
      ),
    ).toThrow(/exhausted/);
  });

  it("respects startAt offset", () => {
    const solutions = solvePuzzle(
      { version: 1, difficulty: 1, k: 1, expiresAt: 9999999999n, nonce: 1n },
      { startAt: 10000n },
    );
    expect(solutions[0]).toBeGreaterThanOrEqual(10000n);
    expect(isValidSolution(1n, solutions[0], 1)).toBe(true);
  });
});

describe("solveChallenge", () => {
  it("returns puzzle, solutions, and solutionB64 from a valid challenge", async () => {
    const fix = buildFixtureChallenge();
    const result = await solveChallenge(fix.b64);

    expect(result.puzzle.difficulty).toBe(fix.difficulty);
    expect(result.puzzle.k).toBe(fix.k);
    expect(result.puzzle.nonce).toBe(fix.nonce);
    expect(result.solutions).toHaveLength(fix.k);
    for (const sol of result.solutions) {
      expect(isValidSolution(fix.nonce, sol, fix.difficulty)).toBe(true);
    }
    expect(typeof result.solutionB64).toBe("string");
    expect(result.solutionB64.length).toBeGreaterThan(0);
  });

  it("throws for an invalid challenge", async () => {
    await expect(solveChallenge("notbase64!!!")).rejects.toThrow();
  });
});
