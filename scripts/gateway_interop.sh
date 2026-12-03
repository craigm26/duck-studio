#!/usr/bin/env bash
# Prove Studio's gateway client against Pollen's own code, on this machine.
#
#   scripts/gateway_interop.sh vectors   # regenerate the Noise fixture from Pollen's crates
#   scripts/gateway_interop.sh run       # start Pollen's duck-gateway and btd lane, run the Swift
#                                        # interop tests against them (right code and wrong code)
#
# What runs is Pollen's: `duck-gateway` (the binary, unmodified), `btd::lane::serve` and its routing
# table, `duck-auth`. What is ours: tools/gateway-harness, which links those crates, stands in for
# robotd/configd/updaterd/nfcd behind the lane, and stands in for mediad's signalling server
# behind the media door (no camera on this machine).
#
# Not a check_*.sh gate: it clones Pollen's repository and builds Rust, which takes minutes. Run it
# when the gateway client or MICRODUCK_COMMIT changes.
#
# Env: MICRODUCK_DIR (a clone to reuse; default ~/.cache/duck-studio/microduck),
#      CARGO_TARGET_DIR (default ~/.cache/duck-studio/gateway-target),
#      SWIFT_BIN (default ~/swift-6.3.3/usr/bin).
set -euo pipefail

MICRODUCK_COMMIT=7b560444a3858e8df07c9909e3384cd98a259031
mode="${1:-run}"
repo="$(cd "$(dirname "$0")/.." && pwd)"
clone="${MICRODUCK_DIR:-$HOME/.cache/duck-studio/microduck}"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$HOME/.cache/duck-studio/gateway-target}"
swift_bin="${SWIFT_BIN:-$HOME/swift-6.3.3/usr/bin}"
fixture="$repo/StudioKit/Tests/StudioKitTests/Fixtures/DuckGateway/noise-vectors.json"

if [ ! -d "$clone/.git" ]; then
  mkdir -p "$clone"
  git -C "$clone" init -q
  git -C "$clone" remote add origin https://github.com/pollen-robotics/microduck
fi
if [ "$(git -C "$clone" rev-parse HEAD 2>/dev/null || true)" != "$MICRODUCK_COMMIT" ]; then
  git -C "$clone" fetch -q --depth 1 origin "$MICRODUCK_COMMIT"
  git -C "$clone" checkout -q "$MICRODUCK_COMMIT"
fi

# The harness joins the clone's workspace so it resolves through Pollen's Cargo.lock.
rm -rf "$clone/gateway-harness"
cp -r "$repo/tools/gateway-harness" "$clone/gateway-harness"
if ! grep -q '"gateway-harness"' "$clone/Cargo.toml"; then
  sed -i 's/^members = \[/members = ["gateway-harness", /' "$clone/Cargo.toml"
fi
(cd "$clone" && nice cargo build -q -j2 -p duck-gateway -p gateway-harness)
bin="$CARGO_TARGET_DIR/debug"

if [ "$mode" = "vectors" ]; then
  mkdir -p "$(dirname "$fixture")"
  "$bin/gateway-harness" vectors | python3 -c '
import json, sys
v = json.load(sys.stdin)
v["source"] = "pollen-robotics/microduck@" + sys.argv[1] + " via tools/gateway-harness (snow 0.10, duck-auth)"
print(json.dumps(v, indent=2, sort_keys=True))' "$MICRODUCK_COMMIT" > "$fixture"
  echo "wrote $fixture"
  exit 0
fi

work="$(mktemp -d)"
pids=()
cleanup() { for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done; rm -rf "$work"; }
trap cleanup EXIT

free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])'; }
media_port=$(free_port); lane_port=$(free_port); signalling_port=$(free_port)

robot_id="$("$bin/gateway-harness" first-name)"
key="$(head -c 32 /dev/urandom | od -An -tx1 -v | tr -d ' \n')"
umask 077
printf '%s' "$key" > "$work/key"

"$bin/gateway-harness" lane "$work/lane.sock" "$work/daemons" > "$work/lane.log" 2>&1 & pids+=($!)
"$bin/gateway-harness" mediad "$signalling_port" > "$work/mediad.log" 2>&1 & pids+=($!)
for _ in $(seq 50); do [ -S "$work/lane.sock" ] && grep -q ready "$work/mediad.log" && break; sleep 0.1; done
RUST_LOG=info "$bin/duck-gateway" --key-file "$work/key" \
  --listen "127.0.0.1:$media_port" --lane-listen "127.0.0.1:$lane_port" \
  --mediad "127.0.0.1:$signalling_port" --lane "$work/lane.sock" > "$work/gateway.log" 2>&1 & pids+=($!)
for _ in $(seq 50); do grep -q "authenticated gateway listening" "$work/gateway.log" && break; sleep 0.1; done

echo "duck-gateway listening: media $media_port, lane $lane_port, robot id $robot_id"
status=0
(cd "$repo/StudioKit" && PATH="$swift_bin:$PATH" SWIFT_BACKTRACE=enable=no \
  DUCK_GATEWAY_INTEROP_HOST=127.0.0.1 DUCK_GATEWAY_INTEROP_MEDIA_PORT="$media_port" \
  DUCK_GATEWAY_INTEROP_LANE_PORT="$lane_port" DUCK_GATEWAY_INTEROP_CODE="md1:$robot_id:$key" \
  swift test --filter DuckGatewayInteropTests) || status=$?

echo "--- duck-gateway (Pollen's binary) said:"
grep -E "authenticated|did not prove|unreachable" "$work/gateway.log" | sed -E 's/^[^ ]+ +//' || true
echo "--- what reached the stand-in daemons behind Pollen's lane:"
cat "$work/lane.log"
echo "--- what reached the signalling stand-in:"
cat "$work/mediad.log"
if grep -q '"robot.move"' "$work/lane.log"; then
  echo "FAIL: robot.move reached a daemon through the lane"; status=1
fi
exit "$status"
