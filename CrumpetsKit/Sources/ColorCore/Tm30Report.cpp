// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#include "Tm30Report.hpp"
#include "CieXyz1931TwoDegData.hpp"
#include "DataSeqIterp.hpp"
#include "Ohno2013.hpp"
#include "Cri.hpp"
#include "CriData.hpp"
#include "Metrics.hpp"

namespace Tm30 {

namespace {

// Below about 1140 K the reference illuminant leaves some TM-30 hue bins without color samples.
// Above 25000 K the CIE daylight series that gives the reference is undefined.
constexpr double minimumCct = 1150.0;
constexpr double maximumCct = 25000.0;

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

static_assert(CriData::TCS_COUNT == CRI_SAMPLE_COUNT);

Status evaluate(const Measurement &measurement, Report &report)
{
    const auto &spd = measurement.spd;
    if (spd.empty() || spd.front().first > 380.0 || spd.back().first < 780.0)
        return Status::NoCoverage;
    switch (Metrics::exposure(measurement))
    {
        case Metrics::Status::Underexposed:
            return Status::Underexposed;
        case Metrics::Status::Saturated:
            return Status::Saturated;
        case Metrics::Status::Ok:
            break;
        default:
            return Status::ExposureUnknown;
    }

    VisData visible;
    DataSeqIterp sample(spd);
    for (int nm = 380; nm <= 780; ++nm)
        visible.push_back(sample.get(nm));
    if (!allFinite(visible))
        return Status::NotFinite;
    if (ranges::none_of(visible, [](double value) { return value > 0.0; }))
        return Status::NoSignal;

    tie(report.cct, report.duv) = Ohno2013::computeCCT(visible);
    // computeCCT returns a CCT of 0 when the tristimulus values are too small to give a chromaticity.
    if (report.cct == 0.0)
        return Status::NoSignal;
    if (!(report.cct >= minimumCct && report.cct <= maximumCct))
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

    Analysis cri;
    Cri::compute(cri, visible);
    if (ssize(cri.R) != CRI_SAMPLE_COUNT)
        return Status::NotFinite;
    report.ra = cri.Ra;
    report.r9 = cri.R[8];
    ranges::copy_n(cri.R.begin(), CRI_SAMPLE_COUNT, report.criR.begin());

    const auto &d = report.details;
    const bool ok = ranges::all_of(d.binCount, [](int count) { return count > 0; })
        && allFinite(array{report.duv, report.x, report.y, report.u, report.v, report.ra, report.r9, d.rf, d.rg})
        && allFinite(report.criR)
        && allFinite(d.rfHj) && allFinite(d.rcsHj) && allFinite(d.rhsHj)
        && allFinite(d.cvgReference) && allFinite(d.cvgTest) && allFinite(d.rfCes)
        && allFinite(d.test) && allFinite(d.reference);
    return ok ? Status::Ok : Status::NotFinite;
}

}

Report report(const Measurement &measurement)
{
    Report result;
    result.status = evaluate(measurement, result);
    if (result.status != Status::Ok)
        result = Report{.status = result.status};
    return result;
}

const char *reason(Status status, const Measurement &measurement)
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
            return Metrics::reason(Metrics::Status::Underexposed, measurement);
        case Status::Saturated:
            return Metrics::reason(Metrics::Status::Saturated, measurement);
        case Status::ExposureUnknown:
            return Metrics::reason(Metrics::Status::ExposureUnknown, measurement);
        case Status::CctOutOfRange:
            return "The TM-30 report covers sources with a CCT from 1150 K to 25000 K.";
        case Status::NotFinite:
            return "TM-30 could not be calculated for this spectrum.";
    }
    return "Unknown TM-30 status.";
}

const array<Rgb, CRI_SAMPLE_COUNT> &criSampleColors()
{
    static const array<Rgb, CRI_SAMPLE_COUNT> colors = [] {
        array<Rgb, CRI_SAMPLE_COUNT> result;
        for (int sample = 0; sample < CRI_SAMPLE_COUNT; ++sample)
        {
            Data reflectance;
            for (int i = 0; i < CriData::TCS_N; ++i)
                reflectance.push_back({380.0 + 5.0 * i, CriData::TCS[sample][i]});
            VisData resampled;
            DataSeqIterp interpolate(reflectance);
            for (int nm = 380; nm <= 780; ++nm)
                resampled.push_back(interpolate.get(nm));
            result[sample] = surfaceColor(resampled);
        }
        return result;
    }();
    return colors;
}

}
