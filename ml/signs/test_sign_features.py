"""The Python shape must behave like the Swift one: run with `python3 -m pytest ml/signs`."""
import numpy as np

import sign_features as sf

OPEN = np.array([[0, 0], [-0.4, 0.3], [-0.6, 0.6], [-0.75, 0.85], [-0.9, 1.1]]
                + [[x, y] for x in (-0.3, 0.0, 0.3, 0.55) for y in (1.0, 1.4, 1.7, 2.0)], float)
FIST = np.array([[0, 0], [-0.4, 0.3], [-0.5, 0.6], [-0.3, 0.8], [-0.1, 0.9]]
                + [[x, y] for x in (-0.3, 0.0, 0.3, 0.55) for y in (1.0, 1.25, 1.05, 0.8)], float)


def stop_sign(size=0.1, at=(0.5, 0.5), length=0.8, fps=15):
    n = int(length * fps)
    return [(k / fps, None, np.array(at) + np.array([0, -k / n * size]) + OPEN * size)
            for k in range(n + 1)]


def dist(a, b):
    return float(np.mean(np.linalg.norm(a - b, axis=1)))


def test_width_matches_swift():
    assert sf.WIDTH == 2 * (20 * 2 + 2 + 1) == 86
    assert sf.shape(stop_sign()).shape == (16, 86)


def test_size_and_place_do_not_matter():
    assert dist(sf.shape(stop_sign(0.2, (0.3, 0.6))), sf.shape(stop_sign(0.07, (0.7, 0.4)))) < 1e-9


def test_speed_does_not_matter_much():
    assert dist(sf.shape(stop_sign(length=0.5)), sf.shape(stop_sign(length=1.4))) < 0.3


def test_a_fist_is_different():
    wave = [(t, None, FIST * 0.1 + np.array([0.5, 0.5])) for t, _, _ in stop_sign()]
    assert dist(sf.shape(stop_sign()), sf.shape(wave)) > 1.2


def test_no_hands_is_none_and_bad_hands_are_dropped():
    assert sf.shape([(0, None, None)]) is None
    sparse = OPEN.copy()
    sparse[10:17] = np.nan
    assert sf.shape([(0, None, sparse)]) is None
    assert not sf.usable(OPEN[:20])


def test_missing_hand_rows_are_zero_and_presence_marks_the_other():
    rows = sf.shape(stop_sign())
    assert np.all(rows[:, :sf.PER_HAND] == 0)
    assert np.all(rows[:, -1] == sf.PRESENCE_WEIGHT)
