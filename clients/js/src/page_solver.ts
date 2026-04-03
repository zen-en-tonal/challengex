/**
 * Page-injection entry point for the Challengex PoW solver.
 *
 * Bundled by esbuild (IIFE format) and embedded inline by
 * `Challengex.ChallengePagePlug` just before `</body>`.
 *
 * Expects the host page to have set:
 *   window.__challengex = { challenge: "<base64-encoded challenge>" }
 *
 * Optional DOM hooks:
 *   [data-challengex-status]  — primary status line
 *   [data-challengex-detail]  — secondary detail/message line
 *   [data-challengex-retry]   — button revealed on failure (hidden by default)
 */
import { solveChallenge } from "./solver_wasm.js";

(async function () {
  const cfg = (window as any).__challengex as
    | { challenge: string }
    | undefined;
  if (!cfg?.challenge) return;

  // Yield once so the browser paints the interstitial page before the
  // SHA-256 loop starts.
  await new Promise<void>((resolve) => setTimeout(resolve, 0));

  setStatus("Verifying your browser\u2026");
  setDetail("Solving proof-of-work challenge. Please wait.");

  try {
    const { solutionB64 } = await solveChallenge(cfg.challenge);

    setStatus("Almost there\u2026");
    setDetail("Sending verification.");

    const resp = await fetch(window.location.href, {
      headers: {
        "x-challenge": cfg.challenge,
        "x-solution": solutionB64,
      },
      credentials: "include",
    });

    if (resp.ok) {
      window.location.reload();
    } else {
      throw new Error(`HTTP ${resp.status}`);
    }
  } catch (err) {
    showRetry(err instanceof Error ? err.message : String(err));
  }

  function setStatus(text: string) {
    document
      .querySelectorAll("[data-challengex-status]")
      .forEach((el) => (el.textContent = text));
  }

  function setDetail(text: string) {
    document
      .querySelectorAll("[data-challengex-detail]")
      .forEach((el) => (el.textContent = text));
  }

  function showRetry(msg: string) {
    setStatus("Verification failed.");
    setDetail(msg);
    document
      .querySelectorAll<HTMLButtonElement>("[data-challengex-retry]")
      .forEach((el) => {
        el.hidden = false;
        el.addEventListener("click", () => window.location.reload());
      });
  }
})();
