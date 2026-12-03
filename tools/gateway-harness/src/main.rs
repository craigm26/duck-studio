//! Duck Studio's test peer for Pollen's `duck-gateway`.
//!
//! Four subcommands, each there so the Swift client is checked against Pollen's code rather than
//! against a Swift copy of it:
//!
//! - `vectors`: a Noise transcript with fixed ephemeral keys, made with `snow` exactly as
//!   `duck-auth` configures it, and cross-checked against `duck-auth` itself in both directions
//!   before it is printed. The Swift unit tests replay it byte for byte.
//! - `first-name`: the robot id `duck-gateway` binds on this machine (from its SoC serial), so the
//!   integration script can write a setup code the gateway will accept.
//! - `lane <socket> <dir>`: Pollen's `btd::lane::serve` (the real routing table, `session::dispatch`)
//!   on `<socket>`, with stand-in daemons on unix sockets in `<dir>`. The stand-ins are ours; the
//!   lane, the refusals and the framing are Pollen's.
//! - `mediad <port>`: a stand-in for mediad's signalling server (webrtcsink's protocol, as
//!   `mediad/webclient/index.html` speaks it) on 127.0.0.1. Ours, not Pollen's: the point is the
//!   WebSocket upgrade and the messages reaching it through the gateway's tunnel.

use std::path::{Path, PathBuf};

use futures_util::{SinkExt, StreamExt};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, UnixListener};
use tokio_tungstenite::tungstenite::Message;

const PATTERN: &str = "Noise_NNpsk0_25519_ChaChaPoly_SHA256";
const CLIENT_CONFIRM: &[u8] = b"microduck client confirmed v1";
const ROBOT_CONFIRM: &[u8] = b"microduck robot confirmed v1";

#[tokio::main]
async fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("vectors") => vectors(),
        Some("first-name") => match robotd_params::serial::this_first_name() {
            Some(name) => println!("{name}"),
            None => {
                eprintln!("no SoC serial on this machine; duck-gateway cannot derive a robot id");
                std::process::exit(2);
            }
        },
        Some("lane") if args.len() == 4 => lane(Path::new(&args[2]), Path::new(&args[3])).await,
        Some("mediad") if args.len() == 3 => mediad(args[2].parse().expect("port")).await,
        _ => {
            eprintln!("usage: gateway-harness vectors | first-name | lane <socket> <dir> | mediad <port>");
            std::process::exit(64);
        }
    }
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn builder<'a>(psk: &'a [u8; 32], prologue: &'a [u8]) -> snow::Builder<'a> {
    snow::Builder::new(PATTERN.parse().unwrap())
        .psk(0, psk)
        .unwrap()
        .prologue(prologue)
        .unwrap()
}

/// The transcript the Swift tests replay, after proving `snow` set up this way IS `duck-auth`.
fn vectors() {
    let robot_id = "duck-a1b2";
    let psk: [u8; 32] = std::array::from_fn(|i| 0x10 + i as u8);
    let client_e: [u8; 32] = std::array::from_fn(|i| 0x40 + i as u8);
    let robot_e: [u8; 32] = std::array::from_fn(|i| 0x80 + i as u8);
    let prologue = format!("microduck-ble-auth-v1:{robot_id}");
    let mut buf = vec![0u8; 65535];

    // 1. A fixed-key snow initiator against duck-auth's own robot side.
    {
        let mut client = builder(&psk, prologue.as_bytes())
            .fixed_ephemeral_key_for_testing_only(&client_e)
            .build_initiator()
            .unwrap();
        let n = client.write_message(&[], &mut buf).unwrap();
        let start = buf[..n].to_vec();
        let (robot, challenge) = duck_auth::RobotConfirm::respond(&psk, robot_id, &start)
            .expect("duck-auth refused snow's first message: the pattern or prologue differs");
        client.read_message(&challenge, &mut buf).unwrap();
        let mut client = client.into_transport_mode().unwrap();
        let n = client.write_message(CLIENT_CONFIRM, &mut buf).unwrap();
        let (mut robot, ready) = robot
            .receive(&buf[..n])
            .expect("duck-auth refused the client confirmation text");
        let n = client.read_message(&ready, &mut buf).unwrap();
        assert_eq!(&buf[..n], ROBOT_CONFIRM, "robot confirmation text differs");
        let n = client.write_message(b"ping", &mut buf).unwrap();
        assert_eq!(robot.open(&buf[..n]).unwrap(), b"ping");
        // And a wrong key is refused at the first message.
        let wrong = [0xEE; 32];
        let mut other = builder(&wrong, prologue.as_bytes()).build_initiator().unwrap();
        let n = other.write_message(&[], &mut buf).unwrap();
        assert!(duck_auth::RobotConfirm::respond(&psk, robot_id, &buf[..n]).is_err());
    }
    // 2. duck-auth's own client against a fixed-key snow responder.
    {
        let (client, start) = duck_auth::ClientStart::begin(&psk, robot_id).unwrap();
        let mut robot = builder(&psk, prologue.as_bytes())
            .fixed_ephemeral_key_for_testing_only(&robot_e)
            .build_responder()
            .unwrap();
        robot.read_message(&start, &mut buf).unwrap();
        let n = robot.write_message(&[], &mut buf).unwrap();
        let (client, confirm) = client.receive(&buf[..n]).unwrap();
        let mut robot = robot.into_transport_mode().unwrap();
        let n = robot.read_message(&confirm, &mut buf).unwrap();
        assert_eq!(&buf[..n], CLIENT_CONFIRM);
        let n = robot.write_message(ROBOT_CONFIRM, &mut buf).unwrap();
        client.receive(&buf[..n]).expect("duck-auth client refused snow's ready");
    }
    // 3. Both keys fixed: the transcript itself.
    let mut client = builder(&psk, prologue.as_bytes())
        .fixed_ephemeral_key_for_testing_only(&client_e)
        .build_initiator()
        .unwrap();
    let mut robot = builder(&psk, prologue.as_bytes())
        .fixed_ephemeral_key_for_testing_only(&robot_e)
        .build_responder()
        .unwrap();
    let n = client.write_message(&[], &mut buf).unwrap();
    let start = buf[..n].to_vec();
    robot.read_message(&start, &mut buf).unwrap();
    let n = robot.write_message(&[], &mut buf).unwrap();
    let challenge = buf[..n].to_vec();
    client.read_message(&challenge, &mut buf).unwrap();
    let mut client = client.into_transport_mode().unwrap();
    let mut robot = robot.into_transport_mode().unwrap();
    let n = client.write_message(CLIENT_CONFIRM, &mut buf).unwrap();
    let confirm = buf[..n].to_vec();
    robot.read_message(&confirm, &mut buf).unwrap();
    let n = robot.write_message(ROBOT_CONFIRM, &mut buf).unwrap();
    let ready = buf[..n].to_vec();
    client.read_message(&ready, &mut buf).unwrap();

    let up: [&[u8]; 2] = [
        b"{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"robot.mode\"}\n",
        b"GET / HTTP/1.1\r\n",
    ];
    let down: [&[u8]; 1] = [b"{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"mode\":\"walk\"}}\n"];
    let mut up_pairs = Vec::new();
    for plain in up {
        let n = client.write_message(plain, &mut buf).unwrap();
        up_pairs.push(serde_json::json!({"plaintext": hex(plain), "ciphertext": hex(&buf[..n])}));
    }
    let mut down_pairs = Vec::new();
    for plain in down {
        let n = robot.write_message(plain, &mut buf).unwrap();
        down_pairs.push(serde_json::json!({"plaintext": hex(plain), "ciphertext": hex(&buf[..n])}));
    }
    let out = serde_json::json!({
        "pattern": PATTERN,
        "prologue": prologue,
        "robot_id": robot_id,
        "psk": hex(&psk),
        "client_ephemeral": hex(&client_e),
        "robot_ephemeral": hex(&robot_e),
        "start": hex(&start),
        "challenge": hex(&challenge),
        "confirm": hex(&confirm),
        "ready": hex(&ready),
        "client_to_robot": up_pairs,
        "robot_to_client": down_pairs,
        "checked_against": "duck-auth RobotConfirm::respond/receive and ClientStart::begin/receive, both directions",
    });
    println!("{}", serde_json::to_string_pretty(&out).unwrap());
}

/// One stand-in daemon on `path`: answers every request line, and prints what it received so the
/// script can show a refused call never got this far.
fn stand_in(path: PathBuf, who: &'static str) {
    let _ = std::fs::remove_file(&path);
    let listener = UnixListener::bind(&path).expect("bind stand-in");
    tokio::spawn(async move {
        while let Ok((stream, _)) = listener.accept().await {
            tokio::spawn(async move {
                let (read, mut write) = stream.into_split();
                let mut lines = BufReader::new(read).lines();
                while let Ok(Some(line)) = lines.next_line().await {
                    println!("{who} received: {line}");
                    let request: serde_json::Value = match serde_json::from_str(&line) {
                        Ok(v) => v,
                        Err(_) => continue,
                    };
                    let Some(id) = request.get("id").cloned() else { continue };
                    let method = request["method"].as_str().unwrap_or_default();
                    let result = match method {
                        "hello" => serde_json::json!({"api_version": 72, "daemon_version": null, "revision": null}),
                        "robot.mode" => serde_json::json!({"mode": "walk"}),
                        "robot.skills" => serde_json::json!({"skills": [], "built_in": ["bow"]}),
                        _ => serde_json::json!({"accepted": true}),
                    };
                    let reply = serde_json::json!({"jsonrpc": "2.0", "id": id, "result": result});
                    let _ = write.write_all(format!("{reply}\n").as_bytes()).await;
                }
            });
        }
    });
}

async fn lane(socket: &Path, dir: &Path) {
    std::fs::create_dir_all(dir).unwrap();
    let sockets = btd::upstream::Sockets {
        config: dir.join("configd.sock"),
        robot: dir.join("robotd.sock"),
        updater: dir.join("updaterd.sock"),
        nfc: dir.join("nfcd.sock"),
    };
    stand_in(sockets.config.clone(), "configd");
    stand_in(sockets.robot.clone(), "robotd");
    stand_in(sockets.updater.clone(), "updaterd");
    stand_in(sockets.nfc.clone(), "nfcd");
    println!("lane ready");
    btd::lane::serve(socket, sockets).await.expect("lane");
}

async fn mediad(port: u16) {
    let listener = TcpListener::bind(("127.0.0.1", port)).await.expect("bind");
    println!("signalling ready");
    while let Ok((stream, _)) = listener.accept().await {
        tokio::spawn(async move {
            let Ok(mut ws) = tokio_tungstenite::accept_async(stream).await else {
                println!("signalling: upgrade refused");
                return;
            };
            println!("signalling: upgraded");
            let welcome = serde_json::json!({"type": "welcome", "peerId": "consumer-1"});
            let _ = ws.send(Message::text(welcome.to_string())).await;
            while let Some(Ok(message)) = ws.next().await {
                let Message::Text(text) = message else { continue };
                println!("signalling received: {text}");
                let msg: serde_json::Value = serde_json::from_str(&text).unwrap_or_default();
                let reply = match msg["type"].as_str() {
                    Some("list") => serde_json::json!({"type": "list", "producers": [
                        {"id": "producer-1", "meta": {"name": "harness duck", "release": "0.0.0-harness", "api_version": 72}}
                    ]}),
                    Some("startSession") => serde_json::json!({
                        "type": "sessionStarted", "peerId": msg["peerId"], "sessionId": "session-1"
                    }),
                    _ => continue,
                };
                let _ = ws.send(Message::text(reply.to_string())).await;
                if msg["type"] == "startSession" {
                    let offer = serde_json::json!({"type": "peer", "sessionId": "session-1",
                        "sdp": {"type": "offer", "sdp": "v=0\r\n"}});
                    let _ = ws.send(Message::text(offer.to_string())).await;
                }
            }
        });
    }
}
