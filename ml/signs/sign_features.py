"""The shape of a sign, in Python: the same numbers StudioKit's `Signs.shape(of:)` makes.

A model trained on these rows gets the same input on the device, where Apple's Vision hand
pose fills the 21 joints instead of MediaPipe. Keep this file and
StudioKit/Sources/StudioKit/SignWatch.swift in step: a change to one is a change to both, and
`Signs.Book.currentVersion` goes up.

Joint order is MediaPipe's: wrist; thumb CMC, MCP, IP, tip; then MCP, PIP, DIP, tip for the
index, middle, ring and little fingers. Apple's joints are read in the same order.
"""
from __future__ import annotations

import numpy as np

JOINTS = 21
WRIST = 0
MIDDLE_MCP = 9
STEPS = 16
PLACE_WEIGHT = 2.0
PRESENCE_WEIGHT = 3.0
PER_HAND = (JOINTS - 1) * 2 + 2 + 1
WIDTH = PER_HAND * 2


def hand_size(hand: np.ndarray) -> float:
    """Wrist to the middle finger's knuckle. `hand` is (21, 2), NaN for a joint not seen."""
    d = hand[MIDDLE_MCP] - hand[WRIST]
    return float(np.hypot(d[0], d[1]))


def usable(hand: np.ndarray | None) -> bool:
    """A hand needs its wrist, the knuckle that sizes it, and at least 15 joints."""
    if hand is None or hand.shape != (JOINTS, 2):
        return False
    if not np.all(np.isfinite(hand[[WRIST, MIDDLE_MCP]])):
        return False
    if hand_size(hand) <= 0:
        return False
    return int(np.all(np.isfinite(hand), axis=1).sum()) >= 15


def shape(frames: list[tuple[float, np.ndarray | None, np.ndarray | None]]) -> np.ndarray | None:
    """Frames of (time, left, right) as a (STEPS, WIDTH) array, or None when no frame has a hand.

    Mirrors `Signs.shape(of:)`: each hand's joints relative to its own wrist in its own hand
    sizes; the wrist's place relative to the average wrist in clip hand sizes; and presence.
    """
    cleaned = [(t, l if usable(l) else None, r if usable(r) else None) for t, l, r in frames]
    seen = [f for f in cleaned if f[1] is not None or f[2] is not None]
    if not seen:
        return None
    hands = [h for _, l, r in seen for h in (l, r) if h is not None]
    sizes = sorted(hand_size(h) for h in hands)
    scale = sizes[len(sizes) // 2]
    if scale <= 0:
        return None
    middle = np.mean([h[WRIST] for h in hands], axis=0)

    def row(hand: np.ndarray | None) -> np.ndarray:
        if hand is None:
            return np.zeros(PER_HAND)
        w = hand[WRIST]
        own = hand_size(hand)
        rel = (hand[1:] - w) / own
        rel = np.where(np.isfinite(rel), rel, 0.0).reshape(-1)
        place = (w - middle) / scale * PLACE_WEIGHT
        return np.concatenate([rel, place, [PRESENCE_WEIGHT]])

    first, last = seen[0][0], seen[-1][0]
    times = np.array([f[0] for f in seen])
    out = np.zeros((STEPS, WIDTH))
    for k in range(STEPS):
        t = first + (last - first) * k / (STEPS - 1)
        # Nearest frame; the first of equals, as Swift's `min(by:)` picks.
        i = int(np.argmin(np.abs(times - t)))
        _, l, r = seen[i]
        out[k] = np.concatenate([row(l), row(r)])
    return out
