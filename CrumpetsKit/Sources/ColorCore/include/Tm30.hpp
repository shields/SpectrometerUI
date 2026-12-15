// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include "Analysis.hpp"

namespace Tm30 {

constexpr int BIN_COUNT = 16;
constexpr int SAMPLE_COUNT = 99;

using Rgb = array<uint8_t, 3>;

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
    array<Entry, BIN_COUNT> cvgReference{};
    array<Entry, BIN_COUNT> cvgTest{};
    array<double, SAMPLE_COUNT> rfCes{};
    array<double, SAMPLE_COUNT> referenceHue{};
    VisData test;
    VisData reference;
};

optional<Details> analyze(const VisData &testSpd, double cct);

void compute(Analysis &analysis, const VisData &testSpd);

Rgb binColor(int bin);
const array<Rgb, SAMPLE_COUNT> &sampleColors();

// The sRGB color of a surface with this reflectance, sampled at 1 nm from 380 to 780 nm, under D65.
Rgb surfaceColor(const VisData &reflectance);

}
