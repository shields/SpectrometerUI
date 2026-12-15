// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include "Core.hpp"

enum class ExposureStatus
{
    Absent,
    Normal,
    Under,
    Over,
    Unknown,
};

enum class ExposureMode
{
    Unknown,
    Manual,
    Automatic,
};

// A reading with no device frame and an Absent status comes from a spectrum file.
struct ExposureInfo
{
    bool fromDevice = false;
    ExposureStatus status = ExposureStatus::Absent;
    ExposureMode mode = ExposureMode::Unknown;
};

// spd is the measured spectrum, ascending in wavelength.
struct Measurement
{
    Data spd;
    ExposureInfo exposure;
};

struct Analysis
{
    double ee = 0.0;
    double peakWavelength = 0.0;
    double dominantWavelength = 0.0;

    double X = 0.0;
    double Y = 0.0;
    double Z = 0.0;

    double sumXYZ = 0.0;

    double x = 0.0;
    double y = 0.0;

    double cct = 0.0;
    double duv = 0.0;

    vector<double> R;
    double Ra = 0.0;

    double tm30Rf = 0.0;
    double tm30Rg = 0.0;
    vector<double> tm30Rfi;
    array<Entry, 16> tm30TestBins{};
    array<Entry, 16> tm30ReferenceBins{};

    double luminousEfficiency = 0.0;
    double lux = 0.0;

    double scotopic = 0.0;
    double spRatio = 0.0;

    // The α-opic equivalent daylight (D65) illuminances of CIE S 026, in lx.
    double sConeLux = 0.0;
    double mConeLux = 0.0;
    double lConeLux = 0.0;
    double rhodopicLux = 0.0;

    double melanopic = 0.0;
    double melanopicLux = 0.0;
    double mder = 0.0;

    // Photon flux density in umol/(m2 s) of the ANSI/ASABE S640 bands, each integrated with the trapezoid rule:
    // blue 400 to 500 nm, green 500 to 600 nm, red 600 to 700 nm and far-red 700 to 800 nm. ppfd is the sum of the
    // first three, and par the irradiance from 400 to 700 nm in W/m2. A measurement that does not span a band
    // gives that band a partial sum, which Metrics::report withholds.
    double blueFlux = 0.0;
    double greenFlux = 0.0;
    double redFlux = 0.0;
    double farRedFlux = 0.0;
    double ppfd = 0.0;
    double par = 0.0;
};

Analysis analyze(const Measurement &measurement);
