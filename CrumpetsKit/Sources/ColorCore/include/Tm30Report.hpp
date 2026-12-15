// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include "Tm30.hpp"

namespace Tm30 {

constexpr int CRI_SAMPLE_COUNT = 14;

enum class Status
{
    Ok,
    NoCoverage,
    NoSignal,
    Underexposed,
    Saturated,
    ExposureUnknown,
    CctOutOfRange,
    NotFinite,
};

struct Report
{
    Status status = Status::NoSignal;
    double cct = 0.0;
    double duv = 0.0;
    double x = 0.0;
    double y = 0.0;
    double u = 0.0;
    double v = 0.0;
    double ra = 0.0;
    double r9 = 0.0;
    array<double, CRI_SAMPLE_COUNT> criR{};
    Details details;
};

Report report(const Measurement &measurement);
const char *reason(Status status, const Measurement &measurement);

// The CIE 13.3 test color samples TCS01 to TCS14 under D65, in sRGB.
const array<Rgb, CRI_SAMPLE_COUNT> &criSampleColors();

}
