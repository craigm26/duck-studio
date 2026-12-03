# Desktop parity with the iPhone app

Reviewed at each iPhone build. "Later" means planned; "not planned" means the
desktop has no way to do it (no camera stage, no Apple model).

| iPhone | Desktop 0.1 | Notes |
|---|---|---|
| Play: stick, face buttons, Stop disc, Reset | Yes | Keyboard and gamepad as well |
| Play: skates | Yes | |
| Play: Tell / Auto modes | Later | |
| Play modes (Ghost duck, Play): send to a spot, plan then Go, pose with your hands, safe area, laser pointer, ball, talk to the duck, race track, captions | Yes | duckbench's own `playmodes.js`, `play.mjs`, `approach.js`, `reacts.mjs`, pinned in `bench.lock.json`; click the floor in the picture. On the real MuJoCo duck, not the iPhone's kinematic one. Speech only where the browser has recognition and the page may use the microphone (the web build's `Permissions-Policy` blocks it); otherwise the text box and examples. Real-duck send shown disabled. Headset (WebXR) control not in the desktop app |
| Play: scene picker, stage camera | Later | Mouse-wheel zoom only |
| Duck sheet: add your duck, real duck link | Later | Rust side, LAN WebSocket to robotd |
| Moves: robot skills | Yes | Same policies, same keys as the browser sim |
| Moves: saved sequences, plans | Partly | Kept motions only |
| Moves: cards and packs, games, goals | Later | |
| Studio: Poses (pose library) | Yes | `duck-pose/1`, same files |
| Studio: Motions | Yes | `duck-intent/2`, same files |
| Studio: Draft with words | Yes | Ollama or your own key; no on-device Apple model |
| Studio: plan editor, scenes, sounds, mimic | Later | |
| Studio: behaviours, training, evaluations, bench | Later | |
| Talk to your duck (on-device model, BLE) | Not planned | Needs Foundation Models and the phone's Bluetooth path |
| AR, camera, room capture, Explore my room | Not planned for 0.x | |
| Settings: appearance | Yes | Pond Day default, Night Pond, system |
