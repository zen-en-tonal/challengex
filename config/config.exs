import Config

config :esbuild,
  version: "0.23.0",
  # Bundles page_solver.ts → solver.js (IIFE injected inline by ChallengePagePlug)
  solver: [
    args: ~w(
      js/src/page_solver.ts
      --bundle
      --target=es2020
      --format=iife
      --loader:.wasm=binary
      --define:import.meta.url=undefined
      --outfile=../priv/static/challengex/solver.js
    ),
    cd: Path.expand("../clients", __DIR__)
  ],
  # Bundles worker_script.ts → solver_worker.js (for use with WorkerSolverClient)
  worker: [
    args: ~w(
      js/src/worker_script.ts
      --bundle
      --target=es2020
      --format=iife
      --loader:.wasm=binary
      --define:import.meta.url=undefined
      --outfile=../priv/static/challengex/solver_worker.js
    ),
    cd: Path.expand("../clients", __DIR__)
  ]
