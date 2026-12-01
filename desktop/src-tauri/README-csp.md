# Why the desktop CSP allows 'unsafe-eval'

MuJoCo's WebAssembly build (`public/bench/vendor/mujoco.js`, vendored from
duckbench) uses Emscripten's embind, which builds its invoker functions with
`new Function(...)` at load. Without `'unsafe-eval'` the physics never starts:
"Evaluating a string as JavaScript violates the following Content Security
Policy directive". Found by `vite preview`, which serves this same policy.

Scripts still load only from the app itself (`'self'`); nothing remote runs.
