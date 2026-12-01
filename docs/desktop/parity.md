# Desktop parity with the iPhone app

Reviewed at each iPhone build. "Later" means planned; "not planned" means the
desktop has no way to do it (no camera stage, no Apple model).

| iPhone | Desktop 0.1 | Notes |
|---|---|---|
| Play: stick, face buttons, Stop disc, Reset | Yes | Keyboard and gamepad as well |
| Play: skates | Yes | |
| Play: Tell / Auto modes | Later | |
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
