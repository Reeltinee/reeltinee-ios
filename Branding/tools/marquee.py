"""Geometry of the Reeltinee marquee R, in its 240-unit view box."""
from bisect import bisect_right
from itertools import accumulate
from math import dist

R_PATH = ("M52 20 H142 C192 20 214 48 205 84 C200 108 183 125 159 135 L207 205 H150 L109 143 H91 "
          "L74 205 H22 L66 62 H39 Z M105 61 L93 105 H129 C146 105 157 96 160 82 C163 69 154 61 138 61 Z")

SMALL_MAX_PX = 87
BOWL_JUNCTION = (142, 123)


def arc_lengths(points):
    return list(accumulate((dist(a, b) for a, b in zip(points, points[1:])), initial=0))


def point_at(points, lengths, distance):
    if not 0 <= distance <= lengths[-1] + 1e-9:
        raise ValueError(f"Bulb station {distance:g} is outside its centreline")
    i = min(bisect_right(lengths, distance) - 1, len(points) - 2)
    fraction = (distance - lengths[i]) / (lengths[i + 1] - lengths[i])
    return tuple(a + (b - a) * fraction for a, b in zip(points[i], points[i + 1]))


def bulb_style(small):
    """Bulb radius and rim width, in view-box units."""
    return (10.5, 10) if small else (6.5, 7)


def bulb_layout(small):
    """Return the common pitch and (centreline, bulbs) pairs in chase order.

    The top bar and curved bowl set the pitch between the two junctions.
    Branches share their junction bulb and continue at exactly that pitch.
    The fuller layout can start further left in the top cap.
    """
    top = (83, 40.5) if small else (73, 40.5)
    bowl = (top, (137, 40.5), (163, 44), (180, 56), (184, 73),
            (180, 91), (167, 109), (151, 120), BOWL_JUNCTION)
    strokes = (
        (bowl, 5 if small else 8),
        ((BOWL_JUNCTION, (90, 124)), 1 if small else 2),
        ((top, (84, 56), (81, 78), (48, 190)), 4 if small else 6),
        ((BOWL_JUNCTION, (135, 139), (173, 191)), 2 if small else 3),
    )
    pitch = arc_lengths(bowl)[-1] / strokes[0][1]
    layout = []
    for points, count in strokes:
        lengths = arc_lengths(points)
        bulbs = [point_at(points, lengths, i * pitch) for i in range(count + 1)]
        # End the wired stroke at its last station in the foot or bowl return.
        end = bisect_right(lengths, count * pitch - 1e-9)
        layout.append((points[:end] + (bulbs[-1],), bulbs))
    return pitch, layout


def bulb_centres(small):
    _, strokes = bulb_layout(small)
    return list(dict.fromkeys(
        tuple(round(coordinate, 3) for coordinate in point)
        for _, bulbs in strokes for point in bulbs
    ))
