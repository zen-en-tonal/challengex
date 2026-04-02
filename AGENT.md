# AGENT.md — Challengex

## Overview

**Challengex** is a stateless, proof-of-work (PoW) gate designed to protect upstream systems from abuse (e.g. DoS, spam, resource exhaustion).

It enforces a simple rule:

> A request must demonstrate a bounded amount of computational work before it is accepted.

This module is intentionally minimal and **does not perform authentication or authorization**. It is designed to be composed with other middleware (e.g. Capability Plug).

---

## Design Goals

* **Stateless verification** (no DB, no session storage)
* **Constant-time rejection path**
* **Deterministic and reproducible**
* **Low verification cost, high solving cost**
* **Composable with other security layers**

---

## Non-Goals

* Identity verification
* Long-term access control
* Bot detection beyond computational cost
* Protection against GPU/ASIC optimization

---

## Core Concepts

### Puzzle

A signed, time-bound challenge issued by the server.

### Solution

A client-provided value (or set of values) that satisfies the PoW condition.

### Challenge

A self-contained object:

```
Challenge = Puzzle || MAC
```

---

## Data Structures

All multi-byte integers are **big-endian** (network order).

### Puzzle

Wire format: **25 bytes**

```
<<version::8, difficulty::32, k::32, expires_at::64, nonce::64>>
```

| Field        | Type    | Description                                        |
| ------------ | ------- | -------------------------------------------------- |
| `version`    | uint8   | Protocol version. Currently always `1`.            |
| `difficulty` | uint32  | Leading zero bits required (≈ 2^difficulty work)   |
| `k`          | uint32  | Number of valid solutions required                 |
| `expires_at` | uint64  | UNIX timestamp in seconds                          |
| `nonce`      | uint64  | Cryptographically random value (64 bits entropy)   |

---

### Challenge

Wire format: **41 bytes**

```
<<puzzle::binary-25, mac::binary-16>>
```

MAC is computed as:

```
mac = first_16_bytes(HMAC-SHA256(secret, encoded_puzzle))
```

---

### SolutionSet

Wire format:

```
<<count::32, sol_0::64, sol_1::64, ...>>
```

| Field       | Type          | Description                      |
| ----------- | ------------- | -------------------------------- |
| `count`     | uint32        | Number of solutions that follow  |
| `solutions` | uint64[count] | The solution values              |

Constraints:

* `count >= k`
* Duplicate solutions are deduplicated before counting — they do **not** contribute additional valid-solution credit

---

## Proof of Work

A solution is valid if:

```
SHA-256(<<nonce::64, solution::64>>) < T
```

Where:

```
T = 2^(256 - difficulty)
```

This is equivalent to requiring the SHA-256 digest to have at least `difficulty` leading zero bits.

Expected work per solution ≈ 2^difficulty hash evaluations.

---

## Protocol Flow

### 1. Challenge Request

Client sends request without PoW headers.

Server responds:

```
HTTP 401 Unauthorized
X-Challenge: <standard Base64-encoded challenge>
```

---

### 2. Solve

Client decodes the challenge, extracts the puzzle, then finds `k` distinct `uint64` values (`solutions`) satisfying the PoW condition.

---

### 3. Retry Request

Client resends the original request with both headers:

```
X-Challenge: <base64>
X-Solution:  <base64(solution_set)>
```

---

### 4. Verification

Server performs (in order, fail-fast):

1. Decode challenge from Base64
2. MAC verification
3. Expiration check
4. Decode solution set from Base64
5. PoW validation

If all pass → request proceeds to the next plug.
Otherwise → a fresh challenge is issued (HTTP 401 + new `X-Challenge`).

---

## Verification Algorithm

```
verify(challenge_b64, solution_b64, secrets):

  1. challenge  ← base64_decode(challenge_b64)       → :invalid_challenge on failure
  2. puzzle, mac ← split(challenge)
  3. for s in secrets:
       if HMAC-SHA256(s, puzzle)[0:16] == mac → proceed   → :bad_mac if none match
  4. if now > puzzle.expires_at               → :expired
  5. solution_set ← base64_decode(solution_b64)      → :invalid_solution_set on failure
  6. unique_solutions ← deduplicate(solution_set)
  7. valid = 0
  8. for sol in unique_solutions:
       if SHA-256(nonce || sol) < T:
         valid += 1
         if valid >= k: accept (early exit)
  9. if valid < k → :insufficient_solutions
 10. :ok
```

---

## Error Atoms

| Atom                     | Meaning                                              |
| ------------------------ | ---------------------------------------------------- |
| `:invalid_challenge`     | Challenge could not be Base64-decoded or parsed      |
| `:bad_mac`               | MAC does not match any provided secret               |
| `:expired`               | `now > expires_at`                                   |
| `:invalid_solution_set`  | Solution set could not be Base64-decoded or parsed   |
| `:insufficient_solutions`| Fewer than `k` unique valid solutions were found     |

---

## Security Properties

| Property          | Status              |
| ----------------- | ------------------- |
| Stateless         | ✔                   |
| DoS resistance    | ✔                   |
| Replay resistance | Limited (TTL-bound) |
| Spoof resistance  | Partial             |
| Integrity         | ✔ (via HMAC)        |
| Confidentiality   | ✖                   |

---

## Operational Parameters

### Defaults

| Parameter    | Default | Notes                                      |
| ------------ | ------- | ------------------------------------------ |
| `difficulty` | `20`    | Static; adjust for desired work per client |
| `k`          | `1`     | Increase for more stable solving time      |
| `ttl`        | `60`    | Seconds; shorter reduces replay risk       |

### Difficulty

* Static: fixed value (e.g. 18–22)
* Dynamic: adjusted based on system load (future extension)

### Solution Count (`k`)

* Higher values → more stable solving time distribution
* Recommended range: 1–8

### TTL

* Recommended: 30–120 seconds
* Shorter TTL reduces replay risk

---

## Implementation Notes

### Statelessness

* Challenges are never stored server-side
* All validation relies solely on the challenge payload and the server secret

---

### Encoding

* HTTP headers: standard Base64 (`Base.encode64` / `Base.decode64`)

---

### Endianness

* Big-endian (network order) for all binary fields

---

### Hash Function

* SHA-256 via Erlang's `:crypto.hash(:sha256, data)`

---

### MAC

* HMAC-SHA256 truncated to the first **16 bytes** (128 bits)
* Comparison is performed in **constant time** via `:crypto.hash_equals/2`
* Key rotation: provide a list of secrets (`secrets: ["current", "previous"]`); all are tried during verification; new challenges are signed with the **first** (current) secret

---

### Performance

* Challenge decoding and MAC check happen before PoW evaluation
* PoW loop exits as soon as `k` valid solutions are found

---

## Failure Handling

* Always fail fast (first failing step halts the pipeline)
* Error details are never exposed to the client — a fresh challenge is issued regardless of rejection reason

---

## Elixir Modules

| Module                | Responsibility                                              |
| --------------------- | ----------------------------------------------------------- |
| `Challengex`          | Public API: `issue_challenge/2`, `verify/3`                 |
| `Challengex.Plug`     | `Plug` behaviour — enforces PoW on every request            |
| `Challengex.Verifier` | Full verification pipeline                                  |
| `Challengex.Challenge`| Struct, MAC computation, Base64 encode/decode               |
| `Challengex.Puzzle`   | Struct, big-endian binary encode/decode                     |
| `Challengex.SolutionSet` | Struct, binary encode/decode                             |

---

## Integration

### Plug Options

| Option       | Type              | Required | Default | Description                          |
| ------------ | ----------------- | -------- | ------- | ------------------------------------ |
| `:secret`    | binary            | Yes*     | —       | HMAC secret                          |
| `:secrets`   | list of binaries  | Yes*     | —       | Secrets list for key rotation        |
| `:difficulty`| non_neg_integer   | No       | `20`    | PoW difficulty                       |
| `:k`         | pos_integer       | No       | `1`     | Required valid solutions             |
| `:ttl`       | pos_integer       | No       | `60`    | Challenge lifetime (seconds)         |

\* Exactly one of `:secret` or `:secrets` is required.

### Typical Stack

```
Challengex.Plug
   ↓
Capability Plug
   ↓
Application Logic
```

### Example

```elixir
plug Challengex.Plug, secret: "my_hmac_secret", difficulty: 20, k: 2, ttl: 60

# Key rotation
plug Challengex.Plug, secrets: ["current_secret", "previous_secret"]
```

---

## Extensions

Optional features not yet implemented:

* Adaptive difficulty (load-based)
* Proof-of-Work variants (memory-hard)
* Context binding (IP / endpoint hash in puzzle)
* Multi-algorithm support (versioned via `puzzle.version`)

