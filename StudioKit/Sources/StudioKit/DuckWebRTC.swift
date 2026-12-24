import Foundation

/// What was read about Pollen's WebRTC transport, and what is still open.
///
/// THE CLIENT IS `DuckLiveVideo`. This file used to hold a protocol nothing conformed to, while the
/// contract was unread. `pollen-robotics/microduck` is public: `docs/design/remote-webrtc.md`
/// documents the transport and `mediad/webclient/index.html` is a client that speaks it by hand.
/// `DuckSignalling` is the transcription.
public enum DuckWebRTC {

    public static let whatIsKnownNow =
        "The signalling path is no longer a guess. mediad runs the signalling server in its own "
      + "process on port 8443, bound on every interface; a client asks who is producing, starts a "
      + "session with the producer, and ANSWERS the offer the robot makes; SDP and candidates "
      + "travel as one `peer` message with the payload flattened beside the session id; and the "
      + "robot API arrives on a reliable, ordered datachannel called `control` carrying the same "
      + "JSON-RPC one object per line that the Unix socket carries. That transport has no gate of "
      + "its own; since daemon 0.19 the network reaches it only through duck-gateway, which "
      + "checks the setup code first."

    public static let twoThingsStillOpen =
        "Two things are still open. Reaching a duck that is NOT on this network needs a "
      + "signalling path over the internet, a STUN server and a TURN relay — Pollen's own note "
      + "carries that as an open question rather than a design, so it is not ours to guess at "
      + "either. And a studio-to-studio bridge — this app relaying to a duck another phone can "
      + "reach — still has nothing that authorises the relay, which is the same question with a "
      + "worse blast radius, because the peer is a program on somebody else's phone."
}
