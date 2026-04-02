import { describe, it, expect } from "vitest";
import { decodeChallenge, CHALLENGE_SIZE } from "../src/challenge.js";
import { toBase64 } from "../src/codec.js";
import { buildFixtureChallenge } from "./fixtures.js";

describe("decodeChallenge", () => {
  it("decodes puzzle fields from a Base64 challenge", () => {
    const fix = buildFixtureChallenge();
    const { puzzle } = decodeChallenge(fix.b64);

    expect(puzzle.version).toBe(1);
    expect(puzzle.difficulty).toBe(fix.difficulty);
    expect(puzzle.k).toBe(fix.k);
    expect(puzzle.expiresAt).toBe(fix.expiresAt);
    expect(puzzle.nonce).toBe(fix.nonce);
  });

  it("returns puzzleBytes of length 25", () => {
    const fix = buildFixtureChallenge();
    const { puzzleBytes } = decodeChallenge(fix.b64);
    expect(puzzleBytes.length).toBe(25);
  });

  it("returns mac of length 16", () => {
    const fix = buildFixtureChallenge();
    const { mac } = decodeChallenge(fix.b64);
    expect(mac.length).toBe(16);
  });

  it("puzzleBytes matches the first 25 bytes of the raw challenge", () => {
    const fix = buildFixtureChallenge();
    const { puzzleBytes } = decodeChallenge(fix.b64);
    expect(Array.from(puzzleBytes)).toEqual(Array.from(fix.bytes.slice(0, 25)));
  });

  it("throws for a truncated challenge", () => {
    expect(() => decodeChallenge("AAAA")).toThrow(/invalid challenge/);
  });

  it("throws for a challenge with extra bytes", () => {
    const fix = buildFixtureChallenge();
    const longer = new Uint8Array(CHALLENGE_SIZE + 1);
    longer.set(fix.bytes);
    // toBase64 is synchronously importable via the static import at top-level
    expect(() => decodeChallenge(toBase64(longer))).toThrow(/invalid challenge/);
  });

  it("handles the maximum 64-bit nonce (2^64 - 1)", () => {
    const bytes = new Uint8Array(41);
    const view = new DataView(bytes.buffer);
    view.setUint8(0, 1);
    view.setUint32(1, 20, false); // difficulty
    view.setUint32(5, 1, false); // k
    // expires_at
    view.setUint32(9, 0xffffffff, false);
    view.setUint32(13, 0xffffffff, false);
    // nonce = 2^64 - 1
    view.setUint32(17, 0xffffffff, false);
    view.setUint32(21, 0xffffffff, false);
    const b64 = toBase64(bytes);
    const { puzzle } = decodeChallenge(b64);
    expect(puzzle.nonce).toBe(18446744073709551615n);
  });
});
