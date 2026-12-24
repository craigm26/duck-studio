# Reaching a stock Microduck: `duck-gateway`

Read from pollen-robotics/microduck at `7b560444a3858e8df07c9909e3384cd98a259031`
(2026-12-02, daemon 0.23.1). Files: `duck-auth/src/lib.rs`, `duck-auth/src/tcp.rs`,
`duck-auth/src/wire.rs`, `duck-gateway/src/main.rs`, `btd/src/lane.rs`, `btd/src/route.rs`,
`btd/src/session.rs`, `duck-ipc-proto/src/lib.rs`, `robotd-params/src/label.rs`,
`duckctl/src/setup_code.rs`, `duckctl/src/console.rs`, `docs/design/mobile-app.md`,
`docs/design/webrtc-console.md`, `docs/robot/authenticated-app-mvp.md`,
`docs/design/factory-provisioning.md`.

## What changed on the robot

Since daemon 0.19 (`b23644e5`), `mediad` binds 127.0.0.1. Its console and `GET /frame` on 8080
and its signalling on 8443 are no longer on the network. The network reaches one process,
`duck-gateway`, on two TCP ports:

| port | door | joined to, after the handshake |
| --- | --- | --- |
| 9443 | media | `mediad`'s signalling WebSocket, 127.0.0.1:8443 (webrtcsink's protocol) |
| 9444 | Wi-Fi lane | `btd`'s lane socket, `/run/btd/lane.sock` (a Bluetooth session) |

The gateway runs only on a duck with a setup code. Without one it exits cleanly, so the ports
refuse connections. That refusal is how a client tells an older or PIN-mode duck from a secure one.
It serves at most 8 sessions across both doors and gives a handshake 10 seconds.

## The setup code

`md1:<robot id>:<64 hex characters>`. The robot id is the duck's first name, `duck-` and four hex
digits from the SHA-256 of its SoC serial, so a rename does not change it. The 64 hex characters
are the 32-byte key. On a production duck the code is in the ID EEPROM and printed as a QR: the
18-digit label serial, `:`, then the code. A dev board gets one with
`robotctl system setup-code install`. It is a bearer secret.

## The handshake

- Noise pattern `Noise_NNpsk0_25519_ChaChaPoly_SHA256` (snow 0.10): X25519, ChaCha20-Poly1305,
  SHA-256. No static keys. The 32-byte key from the setup code is the PSK, at position 0.
- Prologue: the ASCII bytes `microduck-ble-auth-v1:<robot id>`.
- Message 1, phone to robot (`-> psk, e`): 32-byte ephemeral key and a 16-byte tag over an empty
  payload. 48 bytes.
- Message 2, robot to phone (`<- e, ee`): the same shape. 48 bytes.
- Key confirmation, as the first transport message each way: the phone seals
  `microduck client confirmed v1`; the robot opens it and seals `microduck robot confirmed v1`.
  The phone must open that before it sends anything else.
- A wrong key or a wrong robot id fails when the robot reads message 1. The robot then closes the
  connection without sending anything, so the phone sees the stream end. A wrong code and a code
  for another duck are indistinguishable from the phone, by design.

## Framing

Every message in both directions, handshake and after, is a record: a big-endian `u16` length,
1 to 16384, then that many bytes. After the four handshake records, each record is one Noise
transport message (ciphertext plus a 16-byte tag), with independent nonce counters each way.
A record that fails to decrypt ends the session. The plaintext is the service's own bytes and the
gateway does not parse it; record boundaries carry no meaning. Pollen's proxy reads 4096 bytes at
a time, so its records carry at most 4096 bytes of plaintext.

## The Wi-Fi lane (9444)

A `btd` session that arrived over Wi-Fi. One JSON-RPC 2.0 object per line, `\n`-terminated, both
ways; replies and notifications are interleaved and matched by `id`. No PIN step: the handshake
already proved the code. Routing is `btd/src/route.rs`, the same table as Bluetooth:

- Routed: `hello`, `robot.do`, `robot.skills`, `robot.policies`, `robot.sound`, `robot.mode`,
  `robot.autonomous`, `robot.enable`, `robot.init`, `robot.health`, the `update.*` family except
  pin and reset-to-golden, `net.*`, `system.info`/`setName`/`logs`/`reboot`, and more.
- Refused with `PERMISSION_DENIED` and "`<method>` is not available over Bluetooth; use robotctl
  on the robot": `robot.move`, `robot.head`, `robot.look`, `robot.pose`, `robot.mouth`,
  `robot.stop`, `robot.relax`, `robot.subscribe`, `robot.setMode`, `robot.shutdown`, the pairing
  PIN calls. Steering and the state stream are only on the WebRTC datachannel.
- Lease: a lane with no inbound line for 60 seconds is closed by the robot. Only inbound lines
  renew it. Pollen's app renews the identical Bluetooth lease every 20 seconds with a read-only
  request; Studio sends `hello` every 20 seconds.
- A line longer than `duck_ble::framing::MAX_LINE` closes the lane.

Params are `deny_unknown_fields`: `robot.do {skill}`, `robot.sound {tag, hold?}`,
`robot.autonomous {active}`, `robot.mode` takes none, `hello {api_version, client?}`.

## The media door (9443)

After the handshake the phone sends a WebSocket upgrade (`GET / HTTP/1.1` ...) as the first
plaintext, then speaks webrtcsink's signalling: `welcome`, `list`, `startSession`,
`sessionStarted`, `peer` with `sdp` or `ice`, `endSession`. The producer offers; the phone answers.
Video and the `control` datachannel (the robot creates it) are then WebRTC, peer to peer.
`/frame` and the console page are not reachable through the gateway. Teleop (`robot.move`) goes
over that datachannel, under `mediad`'s route table, and the robot's deadman zeroes the twist when
intents stop arriving (Pollen measured about 0.6 s to `deadman` on a bench robot).

## What is unclear or not covered

- Whether the gateway applies any rate limit to failed handshakes. Nothing in `duck-gateway` does
  beyond the 8-session semaphore and the 10-second deadline.
- The exact WebRTC media behaviour through the gateway on a real duck: ICE candidates are
  exchanged over the tunnel, but media flows directly between phone and duck. Studio's live session
  has run in WebKit on a Mac against a stand-in duck, never against Pollen's `mediad`.
- Factory provisioning (setup code in EEPROM, QR label) is still a proposal in
  `factory-provisioning.md`; the beta board needs `robotctl system setup-code install`.

## How Studio uses it

- `StudioKit/Sources/StudioKit/DuckNoise.swift`: the initiator side of the handshake.
- `DuckGateway.swift`: records, the tunnel, failure words, which path is in use.
- `DuckGatewayLane.swift`: the lane as a `LinePeer` over `.lane`, the keepalive, and the rule
  that only a refused port falls back to the old direct path.
- `DuckGatewayMedia.swift`: the WebSocket upgrade and frames, and `DuckGatewaySignaller`.
- `DuckLiveVideo.swift`: the session over that signalling, in the order Pollen's own page uses, and
  the `control` channel as a `LinePeer` over `.webRTC`. When the session ends, so does the peer.
- `DuckStudio/Sources/LiveVideoHost.swift` and `Resources/duck-live.html`: the WebRTC connection
  itself, in a local page, on WebKit's own stack. No WebRTC library is linked. The page has no
  network code of its own; the app signals through the gateway and asks it for each picture.
- `BridgeLink.swift`: Connect opens the lane, then the live session. If the live session fails or
  drops, the lane stays, the sticks are refused, and the Robot screen says why with a button to try
  again. It never retries by itself.
- `DuckSetupCode.swift`: parsing, and the store protocol (Keychain in the app).

## How it is checked against Pollen's code

- `scripts/gateway_interop.sh vectors` builds `tools/gateway-harness` inside a clone of microduck
  at the pinned commit. The harness runs snow configured as `duck-auth` configures it, with fixed
  ephemeral keys, and asserts `duck-auth`'s own robot and client complete a handshake against it
  before it prints the transcript. That transcript is
  `StudioKit/Tests/StudioKitTests/Fixtures/DuckGateway/noise-vectors.json`, replayed byte for byte
  by `DuckGatewayTests`.
- `scripts/gateway_interop.sh run` starts Pollen's unmodified `duck-gateway` binary with a
  throwaway key, Pollen's `btd::lane::serve` behind it (stand-in daemons behind that), and a
  stand-in signalling server, then runs `DuckGatewayInteropTests`: right code, wrong key, wrong
  robot id, a refused port, `robot.move` refused by Pollen's routing table, and the signalling
  WebSocket through the media door.

`scripts/live_video_check.py` is separate: it runs the app's `LiveVideoHost` in WebKit on the build
Mac against a stand-in duck (`tools/live-video-harness`), and checks H.264, picture rate and
rotation, `robot.stop`, twists, and the end of a session.
