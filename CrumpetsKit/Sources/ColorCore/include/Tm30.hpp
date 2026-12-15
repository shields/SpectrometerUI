// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include "Analysis.hpp"

namespace Tm30 {

constexpr int BIN_COUNT = 16;
constexpr int SAMPLE_COUNT = 99;

using Rgb = array<uint8_t, 3>;

// The level, 1 to 3, of each design intent of ANSI/IES TM-30-24 Table E-1 that a source meets; 0 for none.
struct DesignIntent
{
    int preference = 0;
    int vividness = 0;
    int fidelity = 0;
};

// The arguments are unrounded: the criteria apply to the reported values, which are Rf, Rg and Rf,h1
// rounded to integers and Rcs,h1 (in percent) rounded to a whole percent. The upper limits of the
// preference intents' Rcs,h1 ranges are exclusive, so a source never meets both P1 and V1.
DesignIntent designIntent(double rf, double rg, double rcsH1, double rfH1);

struct Details
{
    double rf = 0.0;
    double rg = 0.0;
    array<double, BIN_COUNT> rfHj{};
    array<double, BIN_COUNT> rcsHj{};
    array<double, BIN_COUNT> rhsHj{};
    array<int, BIN_COUNT> binCount{};
    array<Entry, BIN_COUNT> testAverages{};
    array<Entry, BIN_COUNT> referenceAverages{};
    // The bin center on the unit circle, and the test point: the center plus the bin's average (a', b')
    // difference divided by the reference chroma.
    array<Entry, BIN_COUNT> cvgReference{};
    array<Entry, BIN_COUNT> cvgTest{};
    DesignIntent designIntent;
    array<double, SAMPLE_COUNT> rfCes{};
    array<double, SAMPLE_COUNT> referenceHue{};
    VisData test;
    VisData reference;
};

optional<Details> analyze(const VisData &testSpd, double cct);

void compute(Analysis &analysis, const VisData &testSpd);

// Table B-1 of ANSI/IES TM-30-24, for bar charts, and Table B-2, for the vectors of the color vector graphic.
Rgb barColor(int bin);
Rgb vectorColor(int bin);
const array<Rgb, SAMPLE_COUNT> &sampleColors();

// The sRGB color of a surface with this reflectance, sampled at 1 nm from 380 to 780 nm, under D65.
Rgb surfaceColor(const VisData &reflectance);

}
