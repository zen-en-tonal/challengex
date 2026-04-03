# AGENT.md — Challengex

## Overview

**Challengex** is a stateless, proof-of-work (PoW) gate designed to protect upstream systems from abuse (e.g. DoS, spam, resource exhaustion).

It enforces a simple rule:

> A request must demonstrate a bounded amount of computational work before it is accepted.

After a client passes the PoW check, Challengex issues a signed **receipt token** — a minimal, policy-free attestation that the work was done. Applications decide what the receipt means for their access control. Challengex does **not** own application policy.

Challenge difficulty may be static or request-aware. `Challengex.Plug` accepts either a fixed integer difficulty or an application-defined module that derives difficulty from `Plug.Conn`.

This module is intentionally minimal and **does not perform authentication or authorization**. It is designed to be composed with other middleware (e.g. Capability Plug).

---

## Design Goals

* **Stateless verification** (no DB, no session storage)
* **Constant-time rejection path**
* **Deterministic and reproducible**
* **Low verification cost, high solving cost**
* **Composable with other security layers**
* **Policy-free** — Challengex attests work was done; applications decide what that means

---

## Non-Goals

* Identity verification
* Long-term access control
* Bot detection beyond computational cost
* Protection against GPU/ASIC optimization
* Application-level policy (route binding, quotas, roles)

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

### Receipt

A signed, short-lived PoW attestation issued after a client passes verification. It is policy-free — it records that work was done, not what the client may do next.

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

When `Challengex.Plug` is configured with a dynamic difficulty module, the difficulty field is resolved from the incoming `Plug.Conn` at challenge-issuance time and embedded into the puzzle.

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

### Receipt

Wire format: **49 bytes**

```
<<receipt_body::binary-33, mac::binary-16>>
```

#### Receipt body (33 bytes)

```
<<version::8, difficulty::32, k::32, issued_at::64, expires_at::64, token_nonce::64>>
```

| Field          | Type   | Description                                         |
| -------------- | ------ | --------------------------------------------------- |
| `version`      | uint8  | Protocol version. Currently always `1`.             |
| `difficulty`   | uint32 | PoW difficulty that was satisfied                   |
| `k`            | uint32 | Number of valid solutions that were found           |
| `issued_at`    | uint64 | UNIX timestamp in seconds                           |
| `expires_at`   | uint64 | UNIX timestamp in seconds                           |
| `token_nonce`  | uint64 | Cryptographically random value (64 bits entropy)    |

MAC is computed as:

```
mac = first_16_bytes(HMAC-SHA256(secret, receipt_body))
```

The receipt carries **no application policy** — no route, method, quota, or role claims. Application code reads the receipt struct from `conn.assigns.pow_receipt` and decides what it means.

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

Client sends request without PoW or receipt headers.

Server responds:

```
HTTP 401 Unauthorized
x-challenge: <standard Base64-encoded challenge>
```

---

### 2. Solve

Client decodes the challenge, extracts the puzzle, then finds `k` distinct `uint64` values (`solutions`) satisfying the PoW condition.

---

### 3. Retry Request

Client resends the original request with both headers:

```
x-challenge: <base64>
x-solution:  <base64(solution_set)>
```

---

### 4. Verification and Receipt Issuance

Server performs (in order, fail-fast):

1. Decode challenge from Base64
2. MAC verification
3. Expiration check
4. Decode solution set from Base64
5. PoW validation

If all pass → a signed **receipt** is minted from the verified challenge's embedded difficulty and `k`, returned in the `x-challengex-receipt` response header, and assigned to `conn.assigns.pow_receipt`. The request proceeds.
Otherwise → a fresh challenge is issued (HTTP 401 + new `x-challenge`).

---

### 5. Subsequent Requests (Receipt Flow)

Client presents the receipt instead of re-solving PoW:

```
x-challengex-receipt: <base64(signed_receipt)>
```

Server verifies MAC and expiry. If valid → request proceeds immediately with `conn.assigns.pow_receipt` set. If invalid or expired → a fresh challenge is issued.

The receipt is **checked before** challenge headers — if both are present, receipt takes priority.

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

### Challenge / PoW verification

| Atom                     | Meaning                                              |
| ------------------------ | ---------------------------------------------------- |
| `:invalid_challenge`     | Challenge could not be Base64-decoded or parsed      |
| `:bad_mac`               | MAC does not match any provided secret               |
| `:expired`               | `now > expires_at`                                   |
| `:invalid_solution_set`  | Solution set could not be Base64-decoded or parsed   |
| `:insufficient_solutions`| Fewer than `k` unique valid solutions were found     |

### Receipt verification

| Atom               | Meaning                                         |
| ------------------ | ----------------------------------------------- |
| `:invalid_receipt` | Receipt could not be Base64-decoded or parsed   |
| `:bad_mac`         | MAC does not match any provided secret          |
| `:expired`         | `now > receipt.expires_at`                      |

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

| Parameter      | Default | Notes                                           |
| -------------- | ------- | ----------------------------------------------- |
| `difficulty`   | `20`    | Static by default; may also be resolved per request via module |
| `k`            | `1`     | Increase for more stable solving time           |
| `ttl`          | `60`    | Challenge lifetime in seconds                   |
| `receipt_ttl`  | `300`   | Receipt lifetime in seconds                     |

### Difficulty

* Static: fixed value (e.g. 18–22)
* Request-aware: supply a module implementing `Challengex.Difficulty`; it receives `Plug.Conn` and returns a difficulty in `1..256`
* Application-defined adaptive/load-based policies can be built on top of that callback

### Solution Count (`k`)

* Higher values → more stable solving time distribution
* Recommended range: 1–8

### TTL (Challenge)

* Recommended: 30–120 seconds
* Shorter TTL reduces replay risk

### Receipt TTL

* Should be shorter than session/token lifetime in the application
* A shorter receipt TTL forces more frequent PoW solving

---

## Implementation Notes

### Statelessness

* Challenges are never stored server-side
* All validation relies solely on the challenge payload and the server secret
* Receipts are also stateless; replay within receipt TTL is possible (by design)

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
* Key rotation: provide a list of secrets (`secrets: ["current", "previous"]`); all are tried during verification; new challenges and receipts are signed with the **first** (current) secret

---

### Performance

* Challenge decoding and MAC check happen before PoW evaluation
* PoW loop exits as soon as `k` valid solutions are found
* Receipt verification (MAC + expiry) is O(1) and requires no PoW

---

## Failure Handling

* Always fail fast (first failing step halts the pipeline)
* Error details are never exposed to the client — a fresh challenge is issued regardless of rejection reason

---

## Elixir Modules

| Module                        | Responsibility                                                    |
| ----------------------------- | ----------------------------------------------------------------- |
| `Challengex`                  | Public API: `issue_challenge/2`, `verify/3`, `issue_receipt/4`, `verify_receipt/2` |
| `Challengex.Difficulty`       | Behaviour for request-aware difficulty resolution                 |
| `Challengex.Plug`             | `Plug` behaviour — receipt check → PoW verify → challenge issue   |
| `Challengex.ChallengePagePlug`| `Plug` behaviour — same flow as `Challengex.Plug` but renders an HTML interstitial page with injected browser solver on challenge |
| `Challengex.ChallengePageHTML`| Default Phoenix.Component HEEx renderer for the challenge page   |
| `Challengex.Receipt`          | Struct, sign, encode, verify for PoW receipts                     |
| `Challengex.Verifier`         | Full PoW verification pipeline                                    |
| `Challengex.Challenge`        | Struct, MAC computation, Base64 encode/decode                     |
| `Challengex.Puzzle`           | Struct, big-endian binary encode/decode                           |
| `Challengex.SolutionSet`      | Struct, binary encode/decode                                      |

---

## Integration

### Plug Options

| Option          | Type              | Required | Default | Description                          |
| --------------- | ----------------- | -------- | ------- | ------------------------------------ |
| `:otp_app`      | atom              | No       | —       | OTP app name for runtime config lookup via `Application.get_env/3` |
| `:secret`       | binary            | Yes*     | —       | HMAC secret                          |
| `:secrets`      | list of binaries  | Yes*     | —       | Secrets list for key rotation        |
| `:difficulty`   | pos_integer \| module() | No  | `20`    | PoW difficulty or difficulty resolver module |
| `:k`            | pos_integer       | No       | `1`     | Required valid solutions             |
| `:ttl`          | pos_integer       | No       | `60`    | Challenge lifetime (seconds)         |
| `:receipt_ttl`  | pos_integer       | No       | `300`   | Receipt lifetime (seconds)           |

\* Exactly one of `:secret` or `:secrets` is required (either inline or via application config when `:otp_app` is set).

### `conn.assigns.pow_receipt`

After any passing request, `conn.assigns.pow_receipt` is set to a `%Challengex.Receipt{}` struct. Application code reads this to make access-control decisions. Challengex imposes no policy.

Fields available to the application:

| Field         | Description                                        |
| ------------- | -------------------------------------------------- |
| `difficulty`  | PoW difficulty that was satisfied                  |
| `k`           | Number of valid solutions that were required       |
| `issued_at`   | UNIX timestamp when the receipt was created        |
| `expires_at`  | UNIX timestamp when the receipt expires            |

### Typical Stack

```
Challengex.Plug         ← PoW gate + receipt issuance
   ↓ conn.assigns.pow_receipt
Application Policy Plug ← reads receipt, enforces app-specific rules
   ↓
Application Logic
```

### Example

```elixir
plug Challengex.Plug,
  secret: "my_hmac_secret",
  difficulty: 20,
  k: 2,
  ttl: 60,
  receipt_ttl: 300

# Key rotation
plug Challengex.Plug,
  secrets: ["current_secret", "previous_secret"],
  receipt_ttl: 120

# Request-aware difficulty
plug Challengex.Plug,
  secret: "my_hmac_secret",
  difficulty: MyApp.PowDifficulty

# Runtime configuration via application config (secret set in config/runtime.exs)
# config :my_app, Challengex.Plug, secret: System.fetch_env!("POW_SECRET"), difficulty: 20
plug Challengex.Plug, otp_app: :my_app

# Application reads receipt claims (example downstream plug)
defmodule MyApp.PolicyPlug do
  def call(conn, _opts) do
    case conn.assigns[:pow_receipt] do
      %{difficulty: d} when d >= 20 -> conn
      _ -> conn |> send_resp(403, "") |> halt()
    end
  end
end
```

---

## Extensions

Optional features not yet implemented:

* Built-in adaptive difficulty policies
* Proof-of-Work variants (memory-hard)
* Context binding (IP / endpoint hash in puzzle)
* Multi-algorithm support (versioned via `puzzle.version`)
