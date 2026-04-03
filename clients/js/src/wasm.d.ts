/**
 * Type declaration for .wasm file imports.
 * esbuild inlines these as Uint8Array when --loader:.wasm=binary is set.
 */
declare module "*.wasm" {
  const bytes: Uint8Array;
  export default bytes;
}
