# Glasses and the duck

Status: plan, 2026-12. One page for how smart glasses, a controller on a Pi and Duck Studio share
one Microduck. Nothing here is built in this repo except the onboarding nod (below).

The operator reads; he does not listen. Every state in this flow is something on a screen or a
lens, or a movement of the duck, and never only a sound.

## Visible cues: which moves count

A cue is a move a person can see from across the room. It is read from the duck's own
`robot.skills` answer at run time, and only a name the duck reported is ever sent.

| Cue | Names tried, best first | Where it lives |
|---|---|---|
| "Is this your duck?" (onboarding) | `nod`, `yes` | `Onboarding.nodSkillNames` |
| Hello | `hello`, `wave`, `greet` | `DuckReacts.Reaction.hello.moveNames` |
| Yes / happy | `happy`, `yes` | `DuckReacts.Reaction.happy.moveNames` |

ALL OF THESE NAMES ARE UNVERIFIED FOR A STOCK DUCK. No Pollen source read so far says which of them
a production Microduck lists in `robot.skills`. So each list sits in one constant, a duck that
lists none of them gets the fallback (the hello sound, plus a line on screen telling the person to
look rather than listen: "Nothing moved? Tap No and try again."), and the first real duck session
records what `robot.skills` actually returned.

`robot.do` is carried on the rendezvous lane; `robot.head` is not, so a cue is a whole skill, never
a head angle sent from the glasses.

## One controller at a time

Only one controller drives the duck. Either Duck Studio on the phone, or the controller on the Pi
that the glasses talk to. Never both at once.

Studio's `ControlArbiter` decides between the person's thumbs, a Tell run and an Auto goal inside
the app. It cannot see a controller on the Pi: nothing tells it that a Pi is sending
`robot.move`, and nothing tells the Pi that Studio is. Two controllers would each believe they own
the duck, and a Stop pressed on one would not end a run the other started. So:

- When the glasses drive, Studio stays open with its Stop on screen but does not drive.
- When Studio drives, the Pi controller is not running against that duck.
- A stop from either side is `robot.stop`: the twist goes to zero and the duck stays standing. It
  does not cancel a skill already started, and it is a software command (0 PL/SIL), not an
  emergency stop. To stop the duck for sure, pick the duck up. Neither side ever sends
  `robot.relax` (the duck collapses) or `robot.shutdown`.

## Studio and the Pi never share a Hugging Face token

The rendezvous lane is reached with a Hugging Face sign-in, and the lane's rate limit applies per
token. If Studio and the Pi used the same token, a burst from one (a 429) would block the other,
including its stop. So:

- Studio uses the person's own sign-in on the phone, kept in the Keychain.
- The Pi, if it reaches a real duck at all, uses its own token, in a file the operator puts there
  himself and passes by path. No agent, script or test reads, writes or creates that file.
- The duck's own token stays on the duck.

Until the Pi has its own token, the glasses flow runs against the practice duck only.

## What a session needs first

- The physical stop for a production duck is settled (decision D3). Until then every sentence says
  "pick the duck up" and names no switch, and `ControllerWords.stopIsSoftware` stays unshown
  (`showsStopIsSoftware = false`).
- Walks from the glasses are capped at 0.10 m/s, 3 s and 0.3 m, and run on the practice duck first.
- Sound triggers are labels injected for testing or events from the glasses. A sound can stop the
  duck or put up a card; it never starts a move.
