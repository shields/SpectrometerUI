# SPDX-FileCopyrightText: © 2026 Michael Shields
# SPDX-License-Identifier: BSD-3-Clause

"""Generate the Crumpets app icon: a spectrum-topped crumpet in three-quarter view.

Usage: python3 -I make_icon.py OUTPUT_DIRECTORY

Writes three SVGs, one for each iPadOS home-screen appearance:

- light.svg: the full-colour icon on its own dark backdrop, with a ground shadow.
- dark.svg: the same crumpet on a transparent background, for the system's
  dark backdrop.
- tinted.svg: the crumpet in greys on a transparent background. The system
  colours it with the user's tint, so lightness alone carries the design: a
  light top, dark holes, and the crust and the side as mid-tones.

The three share one geometry and differ only in their Variant.

Each hole is a slightly lumpy circle of radius r in the plane of the top face,
projected the way the top face is: x is kept and y is scaled by K, the top
ellipse's ry/rx. No hole is rotated on screen. A hole's full outline is its
opening together with its lit lip, the same shape shifted down by the lip width.

Every pair of holes is checked on those outlines. The script prints the
smallest gap, and exits non-zero without writing anything if any pair is closer
than GAP or any hole reaches the crust rim. The output is the same bytes on
every run.
"""

import math
import random
import sys
from dataclasses import dataclass, replace
from pathlib import Path

GAP = 6.0
TOP_CX, TOP_CY, TOP_RX, TOP_RY = 512.0, 440.0, 372.0, 236.0
K = TOP_RY / TOP_RX
OUTLINE_POINTS = 72
RIM_LIMIT = 0.84
WALL_MIN_R = 17.0
PATH_MIN_R = 7.0
DEPTH = 0.36

LUMP_SEED = 21
PORE_SEED = 3

type Point = tuple[float, float]
type Stops = tuple[tuple[float, str], ...]


@dataclass(frozen=True)
class Hole:
    cx: float
    cy: float
    r: float
    lip: float
    lumps: tuple[tuple[int, float, float], ...] = ()

    @property
    def depth(self) -> float:
        return round(self.r * K * DEPTH, 1)

    def plane_radius(self, t: float) -> float:
        return 1 + sum(a * math.cos(n * t + p) for n, a, p in self.lumps)

    def opening(self, dy: float = 0.0) -> list[Point]:
        """The projected opening, shifted down by dy. Its widest plane radius is r."""
        ts = [2 * math.pi * i / OUTLINE_POINTS for i in range(OUTLINE_POINTS)]
        scale = self.r / max(self.plane_radius(t) for t in ts)
        return [
            (
                self.cx + scale * self.plane_radius(t) * math.cos(t),
                self.cy + dy + K * scale * self.plane_radius(t) * math.sin(t),
            )
            for t in ts
        ]

    def outlines(self) -> list[list[Point]]:
        return [self.opening(), self.opening(self.lip)]


def segment_distance(p: Point, a: Point, b: Point) -> float:
    dx, dy = b[0] - a[0], b[1] - a[1]
    u = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / (dx * dx + dy * dy)
    u = min(1.0, max(0.0, u))
    return math.hypot(p[0] - a[0] - u * dx, p[1] - a[1] - u * dy)


def inside(p: Point, poly: list[Point]) -> bool:
    hit = False
    for i, a in enumerate(poly):
        b = poly[i - 1]
        if (a[1] > p[1]) != (b[1] > p[1]) and p[0] < a[0] + (p[1] - a[1]) * (
            b[0] - a[0]
        ) / (b[1] - a[1]):
            hit = not hit
    return hit


def polygon_gap(p: list[Point], q: list[Point]) -> float:
    """Distance between two polygons' edges, or a negative number if one holds a vertex of the other."""
    if any(inside(v, q) for v in p) or any(inside(v, p) for v in q):
        return -1.0
    return min(
        min(segment_distance(v, q[i - 1], q[i]) for v in p for i in range(len(q))),
        min(segment_distance(v, p[i - 1], p[i]) for v in q for i in range(len(p))),
    )


def gap(a: Hole, b: Hole) -> float:
    return min(polygon_gap(p, q) for p in a.outlines() for q in b.outlines())


def rim_reach(h: Hole) -> float:
    """Largest normalised radius on the top ellipse that the hole's outline, lip included, reaches."""
    return max(
        math.hypot((x - TOP_CX) / TOP_RX, (y - TOP_CY) / TOP_RY)
        for poly in h.outlines()
        for x, y in poly
    )


# Large and medium holes, placed by hand: centre, plane radius, lip width.
PLACED: list[Hole] = [
    Hole(430, 452, 58, 6),
    Hole(640, 366, 50, 6),
    Hole(566, 540, 48, 6),
    Hole(392, 322, 40, 6),
    Hole(708, 478, 40, 6),
    Hole(300, 520, 44, 6),
    Hole(270, 410, 30, 4),
    Hole(536, 300, 28, 4),
    Hole(764, 392, 27, 4),
    Hole(560, 430, 24, 4),
    Hole(662, 588, 25, 4),
    Hole(430, 588, 28, 4),
    Hole(722, 316, 22, 4),
    Hole(318, 350, 19, 3),
    Hole(788, 492, 15, 3),
    Hole(480, 360, 17, 3),
    Hole(632, 462, 16, 3),
]


# Small holes and pinpricks, denser toward the middle, with uneven spacing.
SCATTERED: list[Hole] = [
    Hole(643.4, 503.4, 9, 2.5),
    Hole(510.9, 491.4, 5, 1.5),
    Hole(796.1, 432.2, 6, 1.5),
    Hole(494.4, 264.7, 4, 1.5),
    Hole(372.5, 561.2, 7, 1.5),
    Hole(517.6, 455, 7, 1.5),
    Hole(606.5, 301.5, 7, 1.5),
    Hole(492.2, 513.4, 12, 2.5),
    Hole(553.3, 365.3, 4.5, 1.5),
    Hole(271.1, 350.8, 10, 2.5),
    Hole(763.2, 523.4, 9, 2.5),
    Hole(717.5, 562.5, 4, 1.5),
    Hole(683.4, 300.6, 6, 1.5),
    Hole(521.1, 406.1, 3, 1.5),
    Hole(700.3, 541.5, 3.5, 1.5),
    Hole(556, 629.9, 3, 1.5),
    Hole(519.1, 371.6, 4.5, 1.5),
    Hole(217.6, 457.6, 9, 2.5),
    Hole(496.6, 406.2, 4, 1.5),
    Hole(754.4, 348.2, 3, 1.5),
    Hole(609.5, 432.9, 6, 1.5),
    Hole(467.9, 287.8, 4, 1.5),
    Hole(329.1, 417.4, 3, 1.5),
    Hole(323.3, 310, 4.5, 1.5),
    Hole(302.2, 317.7, 3, 1.5),
    Hole(500.9, 595.1, 4, 1.5),
    Hole(490.5, 563.8, 12, 2.5),
    Hole(526.1, 627.1, 5, 1.5),
    Hole(372.9, 605.2, 3, 1.5),
    Hole(315.7, 452, 4, 1.5),
    Hole(468, 258.6, 3, 1.5),
    Hole(727, 419.6, 4, 1.5),
    Hole(353.2, 376.6, 4, 1.5),
    Hole(507.9, 433.1, 7, 1.5),
    Hole(571.5, 258.2, 7, 1.5),
    Hole(671.4, 277.5, 5, 1.5),
    Hole(676, 540.5, 7, 1.5),
    Hole(475.3, 600.3, 4, 1.5),
    Hole(350.8, 423, 8, 1.5),
    Hole(419.5, 255.7, 5, 1.5),
    Hole(263.2, 457.1, 3, 1.5),
    Hole(380.6, 532.3, 4, 1.5),
    Hole(243.8, 461.8, 6, 1.5),
    Hole(622.1, 259.2, 3, 1.5),
    Hole(233.4, 484.6, 5, 1.5),
    Hole(528.3, 479.1, 5, 1.5),
    Hole(468.2, 327.3, 3.5, 1.5),
    Hole(758.3, 443.9, 4, 1.5),
    Hole(236.3, 371.6, 5, 1.5),
    Hole(453.4, 299.4, 4, 1.5),
    Hole(619.2, 614.6, 4, 1.5),
    Hole(532.9, 605, 3.5, 1.5),
    Hole(339.9, 456.3, 3, 1.5),
    Hole(331.2, 437.8, 3, 1.5),
    Hole(236, 509.9, 5, 1.5),
    Hole(638.4, 296.8, 4, 1.5),
    Hole(735.6, 535, 4, 1.5),
    Hole(500.4, 622.3, 4.5, 1.5),
    Hole(313.1, 585, 3.5, 1.5),
    Hole(433.5, 542.4, 4, 1.5),
    Hole(752.4, 555.1, 4, 1.5),
    Hole(710, 397.9, 7, 1.5),
]


def lumpy(h: Hole, rng: random.Random) -> Hole:
    """Give a hole an irregular outline in the top plane.

    The second harmonic is aligned with the screen axes, so it stretches the
    hole across or along the view without turning its long axis.
    """
    if h.r < PATH_MIN_R:
        return h
    lumps = (
        (2, rng.uniform(0.0, 0.03), rng.choice([0.0, math.pi])),
        (3, rng.uniform(0.003, 0.010), rng.uniform(0, 2 * math.pi)),
        (4, rng.uniform(0.004, 0.010), rng.uniform(0, 2 * math.pi)),
        (5, rng.uniform(0.002, 0.008), rng.uniform(0, 2 * math.pi)),
    )
    return Hole(h.cx, h.cy, h.r, h.lip, lumps)


def gap_floor(a: Hole, b: Hole) -> float:
    """A cheap lower bound on gap(a, b): each outline lies within r + lip of its hole's centre."""
    return math.hypot(a.cx - b.cx, a.cy - b.cy) - (a.r + a.lip) - (b.r + b.lip)


def gaps_below(holes: list[Hole], limit: float) -> list[tuple[float, Hole, Hole]]:
    """Every pair of holes closer than limit, with its gap, closest first."""
    found = [
        (g, a, b)
        for i, a in enumerate(holes)
        for b in holes[i + 1 :]
        if gap_floor(a, b) < limit and (g := gap(a, b)) < limit
    ]
    return sorted(found, key=lambda pair: pair[0])


def min_gap(holes: list[Hole]) -> float:
    pairs = sorted(
        ((gap_floor(a, b), a, b) for i, a in enumerate(holes) for b in holes[i + 1 :]),
        key=lambda pair: pair[0],
    )
    smallest = math.inf
    for floor, a, b in pairs:
        if floor >= smallest:
            break
        smallest = min(smallest, gap(a, b))
    return smallest


def shape(h: Hole, dy: float = 0.0, extra: str = "") -> str:
    if h.r < PATH_MIN_R:
        return f'<ellipse cx="{h.cx:g}" cy="{h.cy + dy:g}" rx="{h.r:g}" ry="{h.r * K:.2f}"{extra}/>'
    pts = h.opening(dy)
    d = "M" + "L".join(f"{x:.1f},{y:.1f}" for x, y in pts) + "Z"
    return f'<path d="{d}"{extra}/>'


@dataclass(frozen=True)
class Variant:
    """The colours of one appearance of the icon, and whether it has a backdrop."""

    name: str
    backdrop: bool
    top: Stops
    hole_floor: Stops
    hole_wall: Stops
    hole_lip_opacity: float
    crust: tuple[str, str, str]
    side: Stops
    side_highlight: str
    side_base_shade: str
    side_base_shade_opacity: float
    side_base_edge: str
    side_base_edge_opacity: float
    side_top_shade: str
    grain_rgb: tuple[float, float, float]
    pore: str
    pore_lip: str


SPECTRUM_OFFSETS = (0, 0.15, 0.31, 0.47, 0.54, 0.572, 0.6, 0.65, 0.73, 0.82, 1)


def spectrum(*colours: str) -> Stops:
    return tuple(zip(SPECTRUM_OFFSETS, colours, strict=True))


def flat(colour: str) -> Stops:
    return ((0, colour), (1, colour))


LIGHT = Variant(
    name="light",
    backdrop=True,
    top=(
        (0, "#8a2be6"),
        (0.15, "#4046f5"),
        (0.31, "#10b6f5"),
        (0.47, "#1fd058"),
        (0.63, "#ffe21a"),
        (0.81, "#ff8a12"),
        (1, "#f5262c"),
    ),
    hole_floor=spectrum(
        "#4a1090",
        "#1a1fa6",
        "#065f96",
        "#0a7a30",
        "#3a9416",
        "#92b400",
        "#d09c00",
        "#d98f00",
        "#d66a00",
        "#bd4403",
        "#980f16",
    ),
    hole_wall=spectrum(
        "#2a0858",
        "#0f1263",
        "#053a5c",
        "#06461e",
        "#22560a",
        "#506600",
        "#805800",
        "#8a5200",
        "#863a00",
        "#742602",
        "#5c080d",
    ),
    hole_lip_opacity=0.4,
    crust=("#f6c869", "#eeb04c", "#c8802a"),
    side=(
        (0, "#8f4c14"),
        (0.14, "#c98a36"),
        (0.42, "#efc27a"),
        (0.7, "#d79a45"),
        (0.9, "#a8641f"),
        (1, "#7c3f0e"),
    ),
    side_highlight="#ffe0a4",
    side_base_shade="#5a2604",
    side_base_shade_opacity=0.8,
    side_base_edge="#431a02",
    side_base_edge_opacity=0.85,
    side_top_shade="#7a3a0a",
    grain_rgb=(0.36, 0.16, 0.02),
    pore="#5e2a05",
    pore_lip="#ffe6b4",
)

DARK = replace(
    LIGHT,
    name="dark",
    backdrop=False,
    side=(
        (0, "#a8642a"),
        (0.14, "#cf9140"),
        (0.42, "#efc27a"),
        (0.7, "#d99d4a"),
        (0.9, "#b4722c"),
        (1, "#98561e"),
    ),
    side_base_shade_opacity=0.5,
    side_base_edge_opacity=0.5,
)

TINTED = Variant(
    name="tinted",
    backdrop=False,
    top=flat("#f8f8f8"),
    hole_floor=flat("#4c4c4c"),
    hole_wall=flat("#262626"),
    hole_lip_opacity=0.4,
    crust=("#a6a6a6", "#989898", "#868686"),
    side=(
        (0, "#626262"),
        (0.14, "#7a7a7a"),
        (0.42, "#909090"),
        (0.7, "#808080"),
        (0.9, "#6c6c6c"),
        (1, "#5e5e5e"),
    ),
    side_highlight="#fff",
    side_base_shade="#3c3c3c",
    side_base_shade_opacity=0.3,
    side_base_edge="#303030",
    side_base_edge_opacity=0.3,
    side_top_shade="#404040",
    grain_rgb=(0.15, 0.15, 0.15),
    pore="#202020",
    pore_lip="#fff",
)

VARIANTS = (LIGHT, DARK, TINTED)


def hole_markup(holes: list[Hole], v: Variant) -> tuple[str, str]:
    """Return (clipPath defs, drawing markup)."""
    defs: list[str] = []
    lips: list[str] = []
    small: list[str] = []
    walls: list[str] = []
    floors: list[str] = []
    shades: list[str] = []
    small_shade: list[str] = []
    for i, h in enumerate(holes):
        lips.append(shape(h, h.lip))
        if h.r >= WALL_MIN_R:
            defs.append(f'<clipPath id="hc{i}">{shape(h)}</clipPath>')
            walls.append(shape(h))
            floors.append(f'<g clip-path="url(#hc{i})">{shape(h, h.depth)}</g>')
            shades.append(
                f'<g clip-path="url(#hc{i})">{shape(h, h.depth, ' fill="url(#floorShade)"')}</g>'
            )
        else:
            small.append(shape(h))
            small_shade.append(shape(h))
    nl = "\n      "
    draw = f"""  <!-- holes: lit near lip, shaded far wall, deep-colour floor -->
    <g fill="#fff" fill-opacity="{v.hole_lip_opacity:g}">
      {nl.join(lips)}
    </g>
    <g fill="url(#specWall)">
      {nl.join(walls)}
    </g>
    <g fill="url(#specDeep)">
      {nl.join(floors)}
      {nl.join(small)}
    </g>
    <g>
      {nl.join(shades)}
    </g>
    <g fill="url(#smallShade)">
      {nl.join(small_shade)}
    </g>"""
    return "\n    ".join(defs), draw


def pores(rng: random.Random) -> str:
    """Fine pores on the toasted side wall, narrower toward the left and right edges."""
    out: list[str] = []
    pts: list[tuple[float, float, float]] = []
    for _ in range(20000):
        if len(pts) >= 46:
            break
        x = rng.uniform(150, 874)
        u = (x - 512) / 369
        s = math.sqrt(max(0.0, 1 - u * u))
        top = 440 + 236 * s + 16
        bot = 562 + 233 * s - 12
        if bot - top < 20:
            continue
        y = rng.uniform(top, bot)
        r = rng.choice([2, 2.5, 3, 3, 4, 4, 5, 6])
        if any(math.hypot(x - px, y - py) < r + pr + 14 for px, py, pr in pts):
            continue
        pts.append((x, y, r))
        w = r * (0.45 + 0.75 * s)
        hgt = r * rng.uniform(0.55, 0.95)
        slope = round(math.degrees(math.atan(u * 0.62)))
        out.append(
            f'<ellipse cx="{x:.1f}" cy="{y:.1f}" rx="{w:.1f}" ry="{hgt:.1f}" '
            f'transform="rotate({slope} {x:.1f} {y:.1f})"/>'
        )
    return "\n      ".join(out)


def gradient_stops(stops: Stops) -> str:
    return "\n      ".join(
        f'<stop offset="{offset:g}" stop-color="{colour}"/>' for offset, colour in stops
    )


BACKDROP_GRADIENTS = """
    <radialGradient id="bg" cx="512" cy="380" r="780" gradientUnits="userSpaceOnUse">
      <stop offset="0" stop-color="#514b46"/>
      <stop offset="0.55" stop-color="#322e2b"/>
      <stop offset="1" stop-color="#1c1a19"/>
    </radialGradient>
    <radialGradient id="shadow" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0" stop-color="#000" stop-opacity="0.75"/>
      <stop offset="0.72" stop-color="#000" stop-opacity="0.4"/>
      <stop offset="1" stop-color="#000" stop-opacity="0"/>
    </radialGradient>"""

BACKDROP = """
  <rect width="1024" height="1024" fill="url(#bg)"/>

  <ellipse cx="512" cy="792" rx="440" ry="112" fill="url(#shadow)"/>
  <ellipse cx="512" cy="566" rx="372" ry="236" fill="#000" fill-opacity="0.6" filter="url(#blurM)"/>
"""


def svg(v: Variant, holes: list[Hole]) -> str:
    clips, hole_drawing = hole_markup(holes, v)
    side_pores = pores(random.Random(PORE_SEED))
    grain_r, grain_g, grain_b = v.grain_rgb
    return f"""<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>{BACKDROP_GRADIENTS if v.backdrop else ""}
    <linearGradient id="spec" x1="205" y1="0" x2="819" y2="0" gradientUnits="userSpaceOnUse">
      {gradient_stops(v.top)}
    </linearGradient>
    <linearGradient id="specDeep" x1="205" y1="0" x2="819" y2="0" gradientUnits="userSpaceOnUse">
      {gradient_stops(v.hole_floor)}
    </linearGradient>
    <linearGradient id="specWall" x1="205" y1="0" x2="819" y2="0" gradientUnits="userSpaceOnUse">
      {gradient_stops(v.hole_wall)}
    </linearGradient>
    <linearGradient id="floorShade" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0a0308" stop-opacity="0.26"/>
      <stop offset="0.5" stop-color="#0a0308" stop-opacity="0.08"/>
      <stop offset="1" stop-color="#fff" stop-opacity="0.07"/>
    </linearGradient>
    <linearGradient id="smallShade" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0a0308" stop-opacity="0.42"/>
      <stop offset="0.45" stop-color="#0a0308" stop-opacity="0.2"/>
      <stop offset="1" stop-color="#0a0308" stop-opacity="0"/>
    </linearGradient>
    <radialGradient id="topLight" cx="440" cy="300" r="540" gradientUnits="userSpaceOnUse">
      <stop offset="0" stop-color="#fff" stop-opacity="0.22"/>
      <stop offset="0.5" stop-color="#fff" stop-opacity="0.03"/>
      <stop offset="1" stop-color="#000" stop-opacity="0.10"/>
    </radialGradient>
    <radialGradient id="crust" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0.83" stop-color="{v.crust[0]}" stop-opacity="0"/>
      <stop offset="0.91" stop-color="{v.crust[0]}" stop-opacity="0.92"/>
      <stop offset="0.955" stop-color="{v.crust[1]}"/>
      <stop offset="1" stop-color="{v.crust[2]}"/>
    </radialGradient>
    <linearGradient id="sideH" x1="134" y1="0" x2="890" y2="0" gradientUnits="userSpaceOnUse">
      {gradient_stops(v.side)}
    </linearGradient>
    <filter id="blurL" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse">
      <feGaussianBlur stdDeviation="16"/>
    </filter>
    <filter id="blurM" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse">
      <feGaussianBlur stdDeviation="9"/>
    </filter>
    <filter id="blurS" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse">
      <feGaussianBlur stdDeviation="5"/>
    </filter>
    <filter id="grain" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse">
      <feTurbulence type="fractalNoise" baseFrequency="0.035 0.06" numOctaves="3" seed="11"/>
      <feColorMatrix type="matrix" values="0 0 0 0 {grain_r:g}  0 0 0 0 {grain_g:g}  0 0 0 0 {grain_b:g}  1.6 0 0 0 -0.62"/>
    </filter>
    <path id="sidePath" d="M140,440 C135,470 135,528 143,562 A369 233 0 0 0 881,562 C889,528 889,470 884,440 Z"/>
    <clipPath id="sideClip"><use xlink:href="#sidePath"/></clipPath>
    {clips}
  </defs>
{BACKDROP if v.backdrop else ""}
  <!-- side: straight, slightly bulging wall with a flat bottom -->
  <use xlink:href="#sidePath" fill="url(#sideH)"/>
  <g clip-path="url(#sideClip)">
    <ellipse cx="512" cy="500" rx="376" ry="236" fill="none" stroke="{v.side_highlight}" stroke-opacity="0.38" stroke-width="34" filter="url(#blurL)"/>
    <ellipse cx="512" cy="568" rx="369" ry="233" fill="none" stroke="{v.side_base_shade}" stroke-opacity="{v.side_base_shade_opacity:g}" stroke-width="40" filter="url(#blurL)"/>
    <ellipse cx="512" cy="564" rx="369" ry="233" fill="none" stroke="{v.side_base_edge}" stroke-opacity="{v.side_base_edge_opacity:g}" stroke-width="16" filter="url(#blurS)"/>
    <ellipse cx="512" cy="444" rx="372" ry="236" fill="none" stroke="{v.side_top_shade}" stroke-opacity="0.55" stroke-width="26" filter="url(#blurM)"/>
    <rect width="1024" height="1024" filter="url(#grain)" opacity="0.3"/>
    <!-- griddle pores: pale lower lip, then dark pore -->
    <g fill="{v.pore_lip}" fill-opacity="0.26" transform="translate(0.6,1.8)">
      {side_pores}
    </g>
    <g fill="{v.pore}" fill-opacity="0.5">
      {side_pores}
    </g>
  </g>

  <!-- top: its colour, lighting, then the crust feathered in from the rim -->
  <ellipse cx="512" cy="440" rx="372" ry="236" fill="url(#spec)"/>
  <ellipse cx="512" cy="440" rx="372" ry="236" fill="url(#topLight)"/>
  <ellipse cx="512" cy="440" rx="372" ry="236" fill="url(#crust)"/>

{hole_drawing}
</svg>
"""


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(f"usage: {argv[0]} OUTPUT_DIRECTORY", file=sys.stderr)
        return 2
    lump_rng = random.Random(LUMP_SEED)
    holes = [lumpy(h, lump_rng) for h in PLACED + SCATTERED]
    print(f"holes: {len(holes)}  min gap: {min_gap(holes):.2f} px")
    reach = max(rim_reach(h) for h in holes)
    print(f"max rim reach: {reach:.3f}")
    if too_close := gaps_below(holes, GAP):
        for g, a, b in too_close:
            print(f"FAIL gap {g:.2f}: {a} / {b}", file=sys.stderr)
        return 1
    if reach > RIM_LIMIT:
        print("FAIL: a hole reaches the crust rim", file=sys.stderr)
        return 1
    out = Path(argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for v in VARIANTS:
        (out / f"{v.name}.svg").write_text(svg(v, holes))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
