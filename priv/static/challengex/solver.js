/*
 * Challengex browser PoW solver.
 *
 * Injected automatically by Challengex.ChallengePagePlug before </body>.
 * Expects the following to be set before this script runs:
 *
 *   window.__challengex = { challenge: "<base64-encoded challenge>" };
 *
 * The SHA-256 solver runs inside a Web Worker (spawned via a Blob URL) so it
 * never blocks the main thread or the browser's render pipeline.
 *
 * Optional DOM hooks updated by the main thread as solving progresses:
 *
 *   [data-challengex-status]  — primary status line
 *   [data-challengex-detail]  — secondary detail line
 *   [data-challengex-retry]   — button shown on failure (hidden by default)
 *
 * Note: the application's Content-Security-Policy must allow blob: worker
 * sources (worker-src blob:) for the Web Worker to be spawned.
 */
(function () {
  "use strict";

  // ── worker code ────────────────────────────────────────────────────────────
  //
  // Everything inside workerMain() runs in an isolated Worker context —
  // no shared scope with the outer IIFE.  It is serialised via .toString()
  // and spawned from a Blob URL so no separate file is required.

  function workerMain() {
    // SHA-256 round constants (FIPS 180-4).
    var K = new Uint32Array([
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
      0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
      0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
      0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
      0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
      0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
      0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
      0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
      0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]);

    function sha256(data) {
      var len = data.length;
      var bitLen = len * 8;
      var padLen = (len % 64 < 56) ? (56 - len % 64) : (120 - len % 64);
      var padded = new Uint8Array(len + padLen + 8);
      padded.set(data);
      padded[len] = 0x80;
      var dv = new DataView(padded.buffer);
      dv.setUint32(padded.length - 8, Math.floor(bitLen / 0x100000000) >>> 0, false);
      dv.setUint32(padded.length - 4, bitLen >>> 0, false);

      var H = new Uint32Array([
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
      ]);
      var W = new Uint32Array(64);

      for (var i = 0; i < padded.length; i += 64) {
        var bv = new DataView(padded.buffer, i, 64);
        for (var t = 0; t < 16; t++) W[t] = bv.getUint32(t * 4, false);
        for (var t = 16; t < 64; t++) {
          var w15 = W[t - 15];
          var s0 = ((w15 >>> 7) | (w15 << 25)) ^ ((w15 >>> 18) | (w15 << 14)) ^ (w15 >>> 3);
          var w2 = W[t - 2];
          var s1 = ((w2 >>> 17) | (w2 << 15)) ^ ((w2 >>> 19) | (w2 << 13)) ^ (w2 >>> 10);
          W[t] = (W[t - 16] + s0 + W[t - 7] + s1) >>> 0;
        }

        var a = H[0], b = H[1], c = H[2], d = H[3];
        var e = H[4], f = H[5], g = H[6], h = H[7];

        for (var t = 0; t < 64; t++) {
          var S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
          var ch = (e & f) ^ (~e & g);
          var temp1 = (h + S1 + ch + K[t] + W[t]) >>> 0;
          var S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
          var maj = (a & b) ^ (a & c) ^ (b & c);
          var temp2 = (S0 + maj) >>> 0;
          h = g; g = f; f = e; e = (d + temp1) >>> 0;
          d = c; c = b; b = a; a = (temp1 + temp2) >>> 0;
        }

        H[0] = (H[0] + a) >>> 0; H[1] = (H[1] + b) >>> 0;
        H[2] = (H[2] + c) >>> 0; H[3] = (H[3] + d) >>> 0;
        H[4] = (H[4] + e) >>> 0; H[5] = (H[5] + f) >>> 0;
        H[6] = (H[6] + g) >>> 0; H[7] = (H[7] + h) >>> 0;
      }

      var result = new Uint8Array(32);
      var rv = new DataView(result.buffer);
      for (var i = 0; i < 8; i++) rv.setUint32(i * 4, H[i], false);
      return result;
    }

    // Puzzle wire format (25 bytes):
    //   version(1) | difficulty(4) | k(4) | expires_at(8) | nonce(8)
    // followed by mac(16) — total 41 bytes in the challenge.
    function parsePuzzle(challengeB64) {
      var bytes = Uint8Array.from(atob(challengeB64), function (c) { return c.charCodeAt(0); });
      var view = new DataView(bytes.buffer);
      return {
        difficulty: view.getUint32(1, false),
        k:          view.getUint32(5, false),
        nonce:      bytes.slice(17, 25)
      };
    }

    function meetsTarget(hash, difficulty) {
      var fullBytes = difficulty >>> 3;
      var remBits   = difficulty & 7;
      for (var i = 0; i < fullBytes; i++) {
        if (hash[i] !== 0) return false;
      }
      return remBits === 0 || (hash[fullBytes] >>> (8 - remBits)) === 0;
    }

    // PoW: SHA-256(nonce || solution) must have `difficulty` leading zero bits.
    // Both nonce and solution are big-endian uint64.
    function findSolutions(challengeB64) {
      var puzzle = parsePuzzle(challengeB64);
      var msg = new Uint8Array(16);
      var mv  = new DataView(msg.buffer);
      msg.set(puzzle.nonce, 0); // bytes 0..7 = nonce (fixed for all candidates)

      var solutions = [];
      var hi = 0, lo = 0;

      while (solutions.length < puzzle.k) {
        mv.setUint32(8,  hi, false); // bytes 8..11  = solution high word
        mv.setUint32(12, lo, false); // bytes 12..15 = solution low word
        if (meetsTarget(sha256(msg), puzzle.difficulty)) {
          solutions.push(msg.slice(8)); // copy the 8-byte solution
        }
        lo = (lo + 1) >>> 0;
        if (lo === 0) hi = (hi + 1) >>> 0;
      }

      return solutions;
    }

    // Solution-set wire format: count(4) | sol_0(8) | sol_1(8) | ...
    function encodeSolutionSet(solutions) {
      var buf = new Uint8Array(4 + solutions.length * 8);
      var bv  = new DataView(buf.buffer);
      bv.setUint32(0, solutions.length, false);
      for (var i = 0; i < solutions.length; i++) {
        buf.set(solutions[i], 4 + i * 8);
      }
      return buf;
    }

    function toBase64(bytes) {
      var str = "";
      for (var i = 0; i < bytes.length; i++) str += String.fromCharCode(bytes[i]);
      return btoa(str);
    }

    self.onmessage = function (e) {
      try {
        var solutions   = findSolutions(e.data.challenge);
        var solutionB64 = toBase64(encodeSolutionSet(solutions));
        self.postMessage({ ok: true, solutionB64: solutionB64 });
      } catch (err) {
        self.postMessage({ ok: false, error: err.message || "Solver error." });
      }
    };
  }

  // ── spawn worker ───────────────────────────────────────────────────────────

  var workerSrc  = "(" + workerMain.toString() + ")()";
  var workerBlob = new Blob([workerSrc], { type: "application/javascript" });
  var workerUrl  = URL.createObjectURL(workerBlob);

  // ── UI helpers ─────────────────────────────────────────────────────────────

  var statusEl = document.querySelector("[data-challengex-status]");
  var detailEl = document.querySelector("[data-challengex-detail]");
  var retryEl  = document.querySelector("[data-challengex-retry]");

  function setStatus(s) { if (statusEl) statusEl.textContent = s; }
  function setDetail(s) { if (detailEl) detailEl.textContent = s; }

  function showRetry(msg) {
    setStatus("Verification failed.");
    setDetail(msg || "Please retry.");
    if (retryEl) {
      retryEl.hidden = false;
      retryEl.addEventListener("click", function () { window.location.reload(); });
    }
  }

  function cleanup(worker) {
    worker.terminate();
    URL.revokeObjectURL(workerUrl);
  }

  // ── entry point ────────────────────────────────────────────────────────────

  var cfg = window.__challengex;
  if (!cfg || !cfg.challenge) return;

  setStatus("Verifying your browser\u2026");
  setDetail("Solving proof-of-work challenge. Please wait.");

  var worker = new Worker(workerUrl);

  worker.onmessage = function (e) {
    cleanup(worker);

    if (!e.data.ok) {
      showRetry(e.data.error);
      return;
    }

    setStatus("Almost there\u2026");
    setDetail("Sending verification.");

    fetch(window.location.href, {
      headers: {
        "x-challenge": cfg.challenge,
        "x-solution":  e.data.solutionB64
      },
      credentials: "include"
    }).then(function (resp) {
      if (resp.ok) {
        window.location.reload();
      } else {
        throw new Error("HTTP " + resp.status);
      }
    }).catch(function (err) {
      showRetry("Could not verify. " + (err.message || ""));
    });
  };

  worker.onerror = function (err) {
    cleanup(worker);
    showRetry(err.message || "Solver error.");
  };

  worker.postMessage({ challenge: cfg.challenge });
})();
