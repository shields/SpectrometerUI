#include "Tm30Report.hpp"
#include "CieXyz1931TwoDegData.hpp"
#include "DataSeqIterp.hpp"
#include "Ohno2013.hpp"
#include "SpdData.hpp"
#include "Cri.hpp"

namespace Tm30 {

namespace {

bool finite(double value)
{
    return isfinite(value);
}

bool finite(const Entry &entry)
{
    return isfinite(entry.first) && isfinite(entry.second);
}

bool allFinite(const ranges::range auto &values)
{
    return ranges::all_of(values, [](const auto &value) { return finite(value); });
}

Status evaluate(const SpdData &measurement, Report &report)
{
    const auto &spd = measurement.nativeSpd;
    if (spd.isEmpty() || spd.first().first > 380.0 || spd.last().first < 780.0)
        return Status::NoCoverage;
    if (measurement.exposureStatus == u"UNDER"_s)
        return Status::Underexposed;
    if (measurement.exposureStatus == u"OVER"_s)
        return Status::Saturated;

    VisData visible;
    DataSeqIterp sample(spd);
    for (int nm = 380; nm <= 780; ++nm)
        visible.append(sample.get(nm));
    if (!allFinite(visible))
        return Status::NotFinite;
    if (ranges::none_of(visible, [](double value) { return value > 0.0; }))
        return Status::NoSignal;

    tie(report.cct, report.duv) = Ohno2013::computeCCT(visible);
    // computeCCT returns a CCT of 0 when the tristimulus values are too small to give a chromaticity.
    if (report.cct == 0.0)
        return Status::NoSignal;
    if (!(report.cct >= 1000.0 && report.cct <= 25000.0))
        return Status::CctOutOfRange;

    auto details = Tm30::analyze(visible, report.cct);
    if (!details)
        return Status::NoSignal;
    report.details = std::move(*details);

    const XYZ xyz = CieXyz1931TwoDegData::getXyzFromSpdLimited(visible);
    const double sum = xyz.X + xyz.Y + xyz.Z;
    const double denominator = xyz.X + 15.0 * xyz.Y + 3.0 * xyz.Z;
    report.x = xyz.X / sum;
    report.y = xyz.Y / sum;
    report.u = 4.0 * xyz.X / denominator;
    report.v = 9.0 * xyz.Y / denominator;

    SpdData cri;
    Cri::compute(cri, visible);
    if (cri.R.size() != 15)
        return Status::NotFinite;
    report.ra = cri.Ra;
    report.r9 = cri.R[8];

    const auto &d = report.details;
    const bool ok = ranges::all_of(d.binCount, [](int count) { return count > 0; })
        && allFinite(array{report.duv, report.x, report.y, report.u, report.v, report.ra, report.r9, d.rf, d.rg})
        && allFinite(d.rfHj) && allFinite(d.rcsHj) && allFinite(d.rhsHj)
        && allFinite(d.cvgReference) && allFinite(d.cvgTest) && allFinite(d.rfCes)
        && allFinite(d.test) && allFinite(d.reference);
    return ok ? Status::Ok : Status::NotFinite;
}

}

Report report(const SpdData &measurement)
{
    Report result;
    result.status = evaluate(measurement, result);
    if (result.status != Status::Ok)
        result = Report{.status = result.status};
    return result;
}

const char *reason(Status status)
{
    switch (status)
    {
        case Status::Ok:
            return nullptr;
        case Status::NoCoverage:
            return "TM-30 needs a spectrum that covers 380 to 780 nm.";
        case Status::NoSignal:
            return "No visible light was measured.";
        case Status::Underexposed:
            return "The reading is underexposed. Wait for automatic exposure to settle or add light.";
        case Status::Saturated:
            return "The reading is saturated. Reduce the light or the exposure time.";
        case Status::CctOutOfRange:
            return "TM-30 is defined only for a CCT from 1000 K to 25000 K.";
        case Status::NotFinite:
            return "TM-30 could not be calculated for this spectrum.";
    }
    return "Unknown TM-30 status.";
}

}
