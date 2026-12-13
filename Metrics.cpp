#include "Metrics.hpp"
#include "CieXyz1931TwoDegData.hpp"
#include "SpdData.hpp"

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
bool isPurple(const SpdData &measurement)
{
    const auto &locus = CieXyz1931TwoDegData::data;
    const double violet = angleFromEqualEnergy(locus.front());
    const double red = angleFromEqualEnergy(locus.back());
    const double angle = angleFromEqualEnergy(XYZ{measurement.X, measurement.Y, measurement.Z});
    return angle > violet && angle < red;
}

double integrate(const Data &spd)
{
    double sum = 0.0;
    for (qsizetype i = 1; i < spd.size(); ++i)
        sum += (spd[i].first - spd[i - 1].first) * (spd[i].second + spd[i - 1].second) / 2.0;
    return sum;
}

Status evaluate(const SpdData &measurement, Report &report)
{
    if (const auto status = exposure(measurement); status != Status::Ok)
        return status;
    if (measurement.spd.size() < 2)
        return Status::NoSignal;
    if (!isfinite(measurement.lux) || !isfinite(measurement.sumXYZ))
        return Status::NotFinite;
    // SpectrometerWorker::processSpd leaves the chromaticity, the dominant wavelength and the ratios to
    // the illuminance at 0 when the value it would divide by is this small.
    const auto negligible = [](double value) { return !(value > 0.0) || qFuzzyIsNull(value); };
    if (negligible(measurement.lux) || negligible(measurement.sumXYZ))
        return Status::NoSignal;

    const double X = measurement.X, Y = measurement.Y, Z = measurement.Z;
    const double denominator = X + 15.0 * Y + 3.0 * Z;
    report.illuminance = measurement.lux;
    report.irradiance = integrate(measurement.spd);
    report.minNm = measurement.minNm;
    report.maxNm = measurement.maxNm;
    report.x = measurement.x;
    report.y = measurement.y;
    report.u = 4.0 * X / denominator;
    report.v = 9.0 * Y / denominator;
    if (measurement.cct >= minimumCct && measurement.cct <= maximumCct)
    {
        report.cct = measurement.cct;
        report.duv = measurement.duv;
    }
    report.peakWavelength = measurement.peakWavelength;
    report.dominantWavelength = isPurple(measurement) ? 0.0 : measurement.dominantWavelength;
    report.spRatio = measurement.spRatio;
    report.melanopicEdi = measurement.melanopicLux;
    report.melanopicDer = measurement.mder;
    report.blueLightHazard = measurement.eb;
    report.blueLightEfficacy = measurement.eb / measurement.lux;
    report.par = measurement.par;
    report.ppfd = measurement.ppfd;

    const bool finite = ranges::all_of(
        array{report.irradiance, report.minNm, report.maxNm, report.x, report.y, report.u, report.v, report.cct,
              report.duv, report.peakWavelength, report.dominantWavelength, report.spRatio, report.melanopicEdi,
              report.melanopicDer, report.blueLightHazard, report.blueLightEfficacy, report.par, report.ppfd},
        [](double value) { return isfinite(value); });
    return finite ? Status::Ok : Status::NotFinite;
}

}

Status exposure(const SpdData &measurement)
{
    if (measurement.deviceFrame.isEmpty() && measurement.exposureStatus.isEmpty())
        return Status::Ok;
    if (measurement.exposureStatus == u"UNDER"_s)
        return Status::Underexposed;
    if (measurement.exposureStatus == u"OVER"_s)
        return Status::Saturated;
    if (measurement.exposureStatus != u"NORMAL"_s)
        return Status::ExposureUnknown;
    return Status::Ok;
}

Report report(const SpdData &measurement)
{
    Report result;
    result.status = evaluate(measurement, result);
    if (result.status != Status::Ok)
        result = Report{.status = result.status};
    return result;
}

const char *reason(Status status, const SpdData &measurement)
{
    const bool automatic = measurement.exposureMode == u"automatic"_s;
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
