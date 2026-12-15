// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#include "Metrics.hpp"
#include "CieXyz1931TwoDegData.hpp"

namespace Metrics {

namespace {

constexpr double minimumCct = 1000.0;
constexpr double maximumCct = 25000.0;

double angleFromEqualEnergy(const XYZ &xyz)
{
    const double sum = xyz.X + xyz.Y + xyz.Z;
    return atan2(xyz.Y / sum - 1.0 / 3.0, xyz.X / sum - 1.0 / 3.0);
}

// Helpers::dominantWavelength gives a purple the nearest end of the spectrum locus, so a
// chromaticity between the lines from the equal-energy white to the two ends has no dominant
// wavelength.
bool isPurple(const Analysis &analysis)
{
    const auto &locus = CieXyz1931TwoDegData::data;
    const double violet = angleFromEqualEnergy(locus.front());
    const double red = angleFromEqualEnergy(locus.back());
    const double angle = angleFromEqualEnergy(XYZ{analysis.X, analysis.Y, analysis.Z});
    return angle > violet && angle < red;
}

double integrate(const Data &spd)
{
    double sum = 0.0;
    for (size_t i = 1; i < spd.size(); ++i)
        sum += (spd[i].first - spd[i - 1].first) * (spd[i].second + spd[i - 1].second) / 2.0;
    return sum;
}

Status evaluate(const Measurement &measurement, const Analysis &analysis, Report &report)
{
    if (const auto status = exposure(measurement); status != Status::Ok)
        return status;
    if (measurement.spd.size() < 2)
        return Status::NoSignal;
    if (!isfinite(analysis.lux) || !isfinite(analysis.sumXYZ))
        return Status::NotFinite;
    // analyze leaves the chromaticity, the dominant wavelength and the ratios to
    // the illuminance at 0 when the value it would divide by is this small.
    const auto negligible = [](double value) { return !(value > 0.0) || nearZero(value); };
    if (negligible(analysis.lux) || negligible(analysis.sumXYZ))
        return Status::NoSignal;

    report.irradiance = integrate(measurement.spd);
    report.minNm = measurement.spd.front().first;
    report.maxNm = measurement.spd.back().first;
    report.peakWavelength = analysis.peakWavelength;
    const auto spans = [&](double from, double to) { return report.minNm <= from && report.maxNm >= to; };
    report.visibleAvailable = spans(380.0, 780.0);
    if (report.visibleAvailable)
    {
        const double X = analysis.X, Y = analysis.Y, Z = analysis.Z;
        const double denominator = X + 15.0 * Y + 3.0 * Z;
        report.illuminance = analysis.lux;
        report.x = analysis.x;
        report.y = analysis.y;
        report.u = 4.0 * X / denominator;
        report.v = 9.0 * Y / denominator;
        if (analysis.cct >= minimumCct && analysis.cct <= maximumCct)
        {
            report.cct = analysis.cct;
            report.duv = analysis.duv;
        }
        report.dominantWavelength = isPurple(analysis) ? 0.0 : analysis.dominantWavelength;
        report.spRatio = analysis.spRatio;
        report.sConeEdi = analysis.sConeLux;
        report.mConeEdi = analysis.mConeLux;
        report.lConeEdi = analysis.lConeLux;
        report.rhodopicEdi = analysis.rhodopicLux;
        report.melanopicEdi = analysis.melanopicLux;
        report.melanopicDer = analysis.mder;
    }
    report.parAvailable = spans(400.0, 700.0);
    report.par = report.parAvailable ? analysis.par : 0.0;
    report.ppfd = report.parAvailable ? analysis.ppfd : 0.0;
    report.blueAvailable = spans(400.0, 500.0);
    report.blueFlux = report.blueAvailable ? analysis.blueFlux : 0.0;
    report.greenAvailable = spans(500.0, 600.0);
    report.greenFlux = report.greenAvailable ? analysis.greenFlux : 0.0;
    report.redAvailable = spans(600.0, 700.0);
    report.redFlux = report.redAvailable ? analysis.redFlux : 0.0;
    report.farRedAvailable = spans(700.0, 800.0);
    report.farRedFlux = report.farRedAvailable ? analysis.farRedFlux : 0.0;

    const bool finite = ranges::all_of(
        array{report.irradiance, report.minNm, report.maxNm, report.x, report.y, report.u, report.v, report.cct,
              report.duv, report.peakWavelength, report.dominantWavelength, report.spRatio, report.sConeEdi,
              report.mConeEdi, report.lConeEdi, report.rhodopicEdi, report.melanopicEdi, report.melanopicDer,
              analysis.par, analysis.ppfd, analysis.blueFlux, analysis.greenFlux, analysis.redFlux,
              analysis.farRedFlux},
        [](double value) { return isfinite(value); });
    return finite ? Status::Ok : Status::NotFinite;
}

}

Status exposure(const Measurement &measurement)
{
    const auto &info = measurement.exposure;
    if (!info.fromDevice && info.status == ExposureStatus::Absent)
        return Status::Ok;
    if (info.status == ExposureStatus::Under)
        return Status::Underexposed;
    if (info.status == ExposureStatus::Over)
        return Status::Saturated;
    if (info.status != ExposureStatus::Normal)
        return Status::ExposureUnknown;
    return Status::Ok;
}

Report report(const Measurement &measurement, const Analysis &analysis)
{
    Report result;
    result.status = evaluate(measurement, analysis, result);
    if (result.status != Status::Ok)
        result = Report{.status = result.status};
    return result;
}

const char *reason(Status status, const Measurement &measurement)
{
    const bool automatic = measurement.exposure.mode == ExposureMode::Automatic;
    switch (status)
    {
        case Status::Ok:
            return nullptr;
        case Status::NoSignal:
            return "No visible light was measured.";
        case Status::Underexposed:
            return automatic
                ? "The reading is underexposed while automatic exposure adjusts. If readings stay underexposed, the light is too dim for the Y2."
                : "The reading is underexposed, and the Y2 is set to manual exposure. Lengthen the exposure time or add light.";
        case Status::Saturated:
            return automatic
                ? "The reading is saturated while automatic exposure adjusts. If readings stay saturated, the light is too bright for the Y2."
                : "The reading is saturated, and the Y2 is set to manual exposure. Shorten the exposure time or reduce the light.";
        case Status::ExposureUnknown:
            return "The spectrometer did not confirm a good exposure for this reading.";
        case Status::NotFinite:
            return "The light metrics could not be calculated for this spectrum.";
    }
    return "Unknown metrics status.";
}

}
