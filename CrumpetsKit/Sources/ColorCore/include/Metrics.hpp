// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include "Analysis.hpp"

namespace Metrics {

enum class Status
{
    Ok,
    NoSignal,
    Underexposed,
    Saturated,
    ExposureUnknown,
    NotFinite,
};

// Ok for a reading that comes with no exposure report, such as a spectrum file; a spectrometer
// reading must report a normal exposure.
Status exposure(const Measurement &measurement);

// Every value is finite when status is Ok. The values describe measurement.spd, which runs from
// minNm to maxNm and is narrower than measurement.nativeSpd when a wavelength range was chosen for
// the display. cct and duv are 0 when the CCT is outside 1000 to 25000 K; beyond a Duv of 0.05 the
// CCT is only nominal. dominantWavelength is 0 for a purple, which has none.
struct Report
{
    Status status = Status::NoSignal;
    double illuminance = 0.0;
    double irradiance = 0.0;
    double minNm = 0.0;
    double maxNm = 0.0;
    double x = 0.0;
    double y = 0.0;
    double u = 0.0;
    double v = 0.0;
    double cct = 0.0;
    double duv = 0.0;
    double peakWavelength = 0.0;
    double dominantWavelength = 0.0;
    double spRatio = 0.0;
    double melanopicEdi = 0.0;
    double melanopicDer = 0.0;
    double blueLightHazard = 0.0;
    double blueLightEfficacy = 0.0;
    double par = 0.0;
    double ppfd = 0.0;
};

Report report(const Measurement &measurement, const Analysis &analysis);
// Advice for an exposure problem depends on whether the spectrometer adjusts its exposure itself.
const char *reason(Status status, const Measurement &measurement);

}
