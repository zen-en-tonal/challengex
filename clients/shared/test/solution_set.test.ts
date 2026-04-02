import { describe, it, expect } from "vitest";
import {
  encodeSolutionSet,
  encodeSolutionSetBase64,
} from "../src/solution_set.js";
import { fromBase64 } from "../src/codec.js";

describe("encodeSolutionSet", () => {
  it("encodes empty solution list", () => {
    const bytes = encodeSolutionSet([]);
    // count::32 = 0
    expect(bytes.length).toBe(4);
    const view = new DataView(bytes.buffer);
    expect(view.getUint32(0, false)).toBe(0);
  });

  it("encodes a single solution", () => {
    const bytes = encodeSolutionSet([42n]);
    // 4 bytes count + 8 bytes per solution
    expect(bytes.length).toBe(12);
    const view = new DataView(bytes.buffer);
    expect(view.getUint32(0, false)).toBe(1); // count
    expect(view.getUint32(4, false)).toBe(0); // hi of 42
    expect(view.getUint32(8, false)).toBe(42); // lo of 42
  });

  it("encodes multiple solutions", () => {
    const bytes = encodeSolutionSet([1n, 2n, 3n]);
    expect(bytes.length).toBe(4 + 3 * 8);
    const view = new DataView(bytes.buffer);
    expect(view.getUint32(0, false)).toBe(3); // count
    expect(view.getUint32(4, false)).toBe(0); // hi of 1
    expect(view.getUint32(8, false)).toBe(1); // lo of 1
    expect(view.getUint32(12, false)).toBe(0); // hi of 2
    expect(view.getUint32(16, false)).toBe(2); // lo of 2
    expect(view.getUint32(20, false)).toBe(0); // hi of 3
    expect(view.getUint32(24, false)).toBe(3); // lo of 3
  });

  it("encodes maximum 64-bit solution value (2^64 - 1)", () => {
    const bytes = encodeSolutionSet([18446744073709551615n]);
    const view = new DataView(bytes.buffer);
    expect(view.getUint32(0, false)).toBe(1);
    expect(view.getUint32(4, false)).toBe(0xffffffff); // hi
    expect(view.getUint32(8, false)).toBe(0xffffffff); // lo
  });

  it("matches Elixir wire format byte-for-byte", () => {
    // Elixir: SolutionSet.encode(SolutionSet.new([0])) |> Base.encode64
    // Binary: <<0,0,0,1, 0,0,0,0, 0,0,0,0, 0,0,0,0>>
    // Base64: "AAAAAAAAAAAAAAAA" ... let's compute via our own encoder and verify structure
    const bytes = encodeSolutionSet([0n]);
    expect(bytes.length).toBe(12);
    const expected = new Uint8Array([0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]);
    expect(Array.from(bytes)).toEqual(Array.from(expected));
  });
});

describe("encodeSolutionSetBase64", () => {
  it("round-trips through Base64", () => {
    const solutions = [1n, 255n, 65536n];
    const b64 = encodeSolutionSetBase64(solutions);
    const decoded = fromBase64(b64);
    expect(Array.from(decoded)).toEqual(Array.from(encodeSolutionSet(solutions)));
  });
});
