use sha2::{Digest, Sha256};
use wasm_bindgen::prelude::*;

/// Brute-force solve a Challengex puzzle.
///
/// Accepts the raw 25-byte puzzle binary (same bytes the Elixir server encodes
/// into the challenge token) and returns the SolutionSet wire bytes:
///   count::32-BE, sol_0::64-BE, sol_1::64-BE, ...
///
/// Returns `None` (JS `null`) if no solutions are found within `max_iterations`.
///
/// Puzzle wire layout (big-endian, 25 bytes):
///   version::8, difficulty::32, k::32, expires_at::64, nonce::64
#[wasm_bindgen]
pub fn solve_puzzle(puzzle_bytes: &[u8], max_iterations: u32) -> Option<Vec<u8>> {
    if puzzle_bytes.len() != 25 {
        return None;
    }

    let difficulty = u32::from_be_bytes(puzzle_bytes[1..5].try_into().ok()?) as usize;
    let k = u32::from_be_bytes(puzzle_bytes[5..9].try_into().ok()?) as usize;
    let nonce = u64::from_be_bytes(puzzle_bytes[17..25].try_into().ok()?);

    if difficulty == 0 || k == 0 || difficulty > 256 {
        return None;
    }

    let threshold = pow_threshold(difficulty);
    let mut solutions: Vec<u64> = Vec::with_capacity(k);
    let mut candidate: u64 = 0;
    let mut iters: u32 = 0;

    while solutions.len() < k {
        if iters >= max_iterations {
            return None;
        }
        if is_valid_solution(nonce, candidate, &threshold) {
            solutions.push(candidate);
        }
        candidate = candidate.wrapping_add(1);
        iters += 1;
    }

    Some(encode_solution_set(&solutions))
}

/// Check SHA-256(<<nonce::64-BE, solution::64-BE>>) < threshold.
fn is_valid_solution(nonce: u64, solution: u64, threshold: &[u8; 32]) -> bool {
    let mut input = [0u8; 16];
    input[..8].copy_from_slice(&nonce.to_be_bytes());
    input[8..].copy_from_slice(&solution.to_be_bytes());
    let hash = Sha256::digest(&input);
    hash.as_slice() < threshold.as_slice()
}

/// Compute the PoW threshold: 2^(256 - difficulty) as a 32-byte big-endian integer.
/// A hash is valid iff it is strictly less than this threshold,
/// i.e. it has at least `difficulty` leading zero bits.
fn pow_threshold(difficulty: usize) -> [u8; 32] {
    if difficulty >= 256 {
        // 2^0 would be 1; difficulty 256 means the hash must be 0 — impossible.
        return [0u8; 32];
    }
    let n = 256 - difficulty; // bit position from the LSB (0-indexed) to set
    let mut threshold = [0u8; 32];
    // In a big-endian 32-byte array, bit n from the LSB sits in byte[31 - n/8]
    // at bit position n%8 (counting from LSB of that byte).
    let byte_idx = 31 - n / 8;
    let bit_idx = n % 8;
    threshold[byte_idx] = 1 << bit_idx;
    threshold
}

/// Encode solutions as Challengex SolutionSet wire bytes:
///   count::32-BE, sol_0::64-BE, sol_1::64-BE, ...
fn encode_solution_set(solutions: &[u64]) -> Vec<u8> {
    let mut out = Vec::with_capacity(4 + solutions.len() * 8);
    out.extend_from_slice(&(solutions.len() as u32).to_be_bytes());
    for &sol in solutions {
        out.extend_from_slice(&sol.to_be_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn build_puzzle_bytes(difficulty: u32, k: u32, nonce: u64) -> Vec<u8> {
        let mut v = vec![0u8; 25];
        v[0] = 1; // version
        v[1..5].copy_from_slice(&difficulty.to_be_bytes());
        v[5..9].copy_from_slice(&k.to_be_bytes());
        // expires_at: far future (bytes 9..17)
        let far: u64 = 9_999_999_999;
        v[9..17].copy_from_slice(&far.to_be_bytes());
        // nonce (bytes 17..25)
        v[17..25].copy_from_slice(&nonce.to_be_bytes());
        v
    }

    #[test]
    fn test_pow_threshold_difficulty_1() {
        let t = pow_threshold(1);
        // 2^255 → byte[0] bit 7 = 0x80, rest 0
        assert_eq!(t[0], 0x80);
        assert!(t[1..].iter().all(|&b| b == 0));
    }

    #[test]
    fn test_pow_threshold_difficulty_8() {
        let t = pow_threshold(8);
        // 2^248 → byte[0] bit 0 = 0x01, rest 0
        assert_eq!(t[0], 0x01);
        assert!(t[1..].iter().all(|&b| b == 0));
    }

    #[test]
    fn test_pow_threshold_difficulty_9() {
        let t = pow_threshold(9);
        // 2^247 → byte[1] bit 7 = 0x80, rest 0
        assert_eq!(t[0], 0x00);
        assert_eq!(t[1], 0x80);
        assert!(t[2..].iter().all(|&b| b == 0));
    }

    #[test]
    fn test_pow_threshold_difficulty_256() {
        let t = pow_threshold(256);
        // Impossible: threshold is all zeros
        assert!(t.iter().all(|&b| b == 0));
    }

    #[test]
    fn test_solve_difficulty_1_k_1() {
        let puzzle = build_puzzle_bytes(1, 1, 1);
        let result = solve_puzzle(&puzzle, 10_000);
        assert!(result.is_some(), "should find a solution");
        let bytes = result.unwrap();
        // count = 1 (4 bytes) + 1 solution (8 bytes)
        assert_eq!(bytes.len(), 12);
        let count = u32::from_be_bytes(bytes[0..4].try_into().unwrap());
        assert_eq!(count, 1);
    }

    #[test]
    fn test_solve_difficulty_1_k_3() {
        let puzzle = build_puzzle_bytes(1, 3, 1);
        let result = solve_puzzle(&puzzle, 100_000);
        assert!(result.is_some());
        let bytes = result.unwrap();
        assert_eq!(bytes.len(), 4 + 3 * 8);
        let count = u32::from_be_bytes(bytes[0..4].try_into().unwrap());
        assert_eq!(count, 3);
    }

    #[test]
    fn test_solve_returns_none_when_exhausted() {
        // difficulty=200 is extremely hard; max_iterations=1 guarantees failure
        let puzzle = build_puzzle_bytes(200, 1, 0);
        let result = solve_puzzle(&puzzle, 1);
        assert!(result.is_none());
    }

    #[test]
    fn test_solutions_satisfy_pow_condition() {
        let nonce: u64 = 42;
        let puzzle = build_puzzle_bytes(4, 2, nonce);
        let bytes = solve_puzzle(&puzzle, 1_000_000).expect("should solve");
        let count = u32::from_be_bytes(bytes[0..4].try_into().unwrap()) as usize;
        assert_eq!(count, 2);
        let threshold = pow_threshold(4);
        for i in 0..count {
            let sol = u64::from_be_bytes(bytes[4 + i * 8..12 + i * 8].try_into().unwrap());
            assert!(
                is_valid_solution(nonce, sol, &threshold),
                "solution {sol} does not satisfy PoW condition"
            );
        }
    }

    #[test]
    fn test_invalid_puzzle_length() {
        assert!(solve_puzzle(&[0u8; 24], 100).is_none());
        assert!(solve_puzzle(&[0u8; 26], 100).is_none());
    }
}
