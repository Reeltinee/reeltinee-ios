#!/usr/bin/env python3
"""Check the actual marquee SVG geometry. All distances are in the 240-unit box."""
from itertools import combinations
from math import dist
import sys
from xml.etree import ElementTree

from fontTools.pens.basePen import BasePen
from fontTools.svgLib.path import parse_path

from brand import marquee_r
from marquee import arc_lengths, bulb_layout, bulb_style

MIN_RIM_GAP = 2.0
MIN_BULB_GAP = 4.0
PITCH_TOLERANCE = 0.01


class OutlineSampler(BasePen):
    """Flatten the SVG's lines and cubic curves, keeping the counter separate."""

    def __init__(self):
        super().__init__(None)
        self.contours = []

    def _moveTo(self, point):
        self.contours.append([point])

    def _lineTo(self, point):
        self.contours[-1].append(point)

    def _curveToOne(self, b, c, d):
        a = self.contours[-1][-1]
        for step in range(1, 257):
            t = step / 256
            u = 1 - t
            self._lineTo(tuple(u**3*w + 3*u*u*t*x + 3*u*t*t*y + t**3*z
                               for w, x, y, z in zip(a, b, c, d)))

    def _closePath(self):
        self._lineTo(self.contours[-1][0])


def project(point, start, end):
    dx, dy = end[0] - start[0], end[1] - start[1]
    length = dx*dx + dy*dy
    fraction = ((point[0] - start[0])*dx + (point[1] - start[1])*dy) / length
    fraction = min(1, max(0, fraction))
    return dist(point, (start[0] + fraction*dx, start[1] + fraction*dy)), fraction


def segments(points):
    return [(a, b) for a, b in zip(points, points[1:]) if a != b]


def signed_distance(point, edges):
    x, y = point
    crossings = sum((ay > y) != (by > y) and x < ax + (y - ay)*(bx - ax)/(by - ay)
                    for (ax, ay), (bx, by) in edges)
    distance = min(project(point, a, b)[0] for a, b in edges)
    return distance if crossings % 2 else -distance


def check(small):
    svg = ElementTree.fromstring(marquee_r(0, 0, 1, small=small))
    path = svg.find("path")
    rim = float(path.get("stroke-width"))
    sampler = OutlineSampler()
    parse_path(path.get("d"), sampler)
    edges = [edge for contour in sampler.contours for edge in segments(contour)]
    bulbs = [((float(c.get("cx")), float(c.get("cy"))), float(c.get("r"))) for c in svg.findall("circle")]
    expected_radius, expected_rim = bulb_style(small)
    if len(bulbs) < 2 or rim != expected_rim or any(r != expected_radius for _, r in bulbs):
        print("Missing bulbs or unexpected bulb radius or rim width", file=sys.stderr)
        return False
    rim_gap, closest = min((signed_distance(p, edges) - rim/2 - r, p) for p, r in bulbs)
    bulb_gap = min(dist(a, b) - ra - rb for (a, ra), (b, rb) in combinations(bulbs, 2))

    pitch, layout = bulb_layout(small)
    pitch_error = 0
    covered = set()
    for line, expected in layout:
        lengths = arc_lengths(line)
        positions = []
        for target in expected:
            centre, _ = min(bulbs, key=lambda bulb: dist(bulb[0], target))
            if dist(centre, target) > 0.001:
                print(f"Missing or displaced bulb at {target}", file=sys.stderr)
                return False
            covered.add(centre)
            _, along = min(
                (distance, offset + t*dist(a, b))
                for (a, b), offset in zip(segments(line), lengths)
                for distance, t in [project(centre, a, b)]
            )
            positions.append(along)
        pitch_error = max(pitch_error, *(abs(b - a - pitch) for a, b in zip(positions, positions[1:])))

    print(f"{'Small' if small else 'Full'}: {len(bulbs)} bulbs, radius {bulbs[0][1]:g}, "
          f"pitch {pitch:.3f}, rim gap {rim_gap:.3f} at {closest}, "
          f"bulb gap {bulb_gap:.3f}, pitch error {pitch_error:.4f}")
    return (len(covered) == len(bulbs) and rim_gap >= MIN_RIM_GAP
            and bulb_gap >= MIN_BULB_GAP and pitch_error <= PITCH_TOLERANCE)


if __name__ == "__main__":
    print(f"Minimum rim gap {MIN_RIM_GAP:g}, minimum bulb gap {MIN_BULB_GAP:g}, "
          f"maximum pitch error {PITCH_TOLERANCE:g}")
    sys.exit(0 if all([check(False), check(True)]) else 1)
