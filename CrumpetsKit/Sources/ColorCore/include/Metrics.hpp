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

// Every value is finite when status is Ok. minNm and maxNm are the first and last wavelengths of
// measurement.spd. cct and duv are 0 when the CCT is outside 1000 to 25000 K; beyond a Duv of 0.05 the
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
    double sConeEdi = 0.0;
    double mConeEdi = 0.0;
    double lConeEdi = 0.0;
    double rhodopicEdi = 0.0;
    double melanopicEdi = 0.0;
    double melanopicDer = 0.0;
    // A band's values are 0 and its flag false when measurement.spd does not span the band: 400 to 700 nm for par
    // and ppfd, 400 to 500, 500 to 600, 600 to 700 and 700 to 800 nm for the blue, green, red and far-red fluxes.
    double par = 0.0;
    double ppfd = 0.0;
    bool parAvailable = false;
    double blueFlux = 0.0;
    bool blueAvailable = false;
    double greenFlux = 0.0;
    bool greenAvailable = false;
    double redFlux = 0.0;
    bool redAvailable = false;
    double farRedFlux = 0.0;
    bool farRedAvailable = false;
};

Report report(const Measurement &measurement, const Analysis &analysis);
// Advice for an exposure problem depends on whether the spectrometer adjusts its exposure itself.
const char *reason(Status status, const Measurement &measurement);

}
