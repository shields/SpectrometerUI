// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#include "Analysis.hpp"
#include "Helpers.hpp"
#include "Cri.hpp"
#include "Tm30.hpp"
#include "Ohno2013.hpp"
#include "DataSeqIterp.hpp"
#include "LuminousEfficiencyData.hpp"
#include "AlphaOpicActionData.hpp"
#include "CieXyz1931TwoDegData.hpp"
#include "ScotopicEfficiencyData.hpp"

Analysis analyze(const Measurement &measurement)
{
    constexpr double luxMultiplier = 683.002;
    constexpr double scotopicMultiplier = 1700.06;
    // K_α,v^D65 in W/lm: each α-opic irradiance per lux of CIE D65, from CIE S 026.
    constexpr AlphaOpicAction::Weights efficacyD65{
        .sCone = 0.8173e-3, .mCone = 1.4558e-3, .lCone = 1.6289e-3, .rhodopic = 1.4497e-3, .melanopic = 1.3262e-3};

    Analysis result;
    if (measurement.spd.empty())
        return result;

    for (double irradiance : measurement.spd | views::values)
        result.ee += irradiance;
    result.peakWavelength = ranges::max_element(measurement.spd, {}, &Entry::second)->first;

    {
        DataSeqIterp dsi(measurement.spd);

        auto getNormalizedIrradiance = [&dsi](const double wavelength, const double step = 1.0) {
            return dsi.get(wavelength) * step;
        };

        for (auto [wavelength, cieXYZ] : CieXyz1931TwoDegData::dataWithWavelength())
        {
            const auto normalizedIrradiance = getNormalizedIrradiance(wavelength);
            result.X += normalizedIrradiance * cieXYZ.X;
            result.Y += normalizedIrradiance * cieXYZ.Y;
            result.Z += normalizedIrradiance * cieXYZ.Z;
        }
        result.sumXYZ = result.X + result.Y + result.Z;
        if (!nearZero(result.sumXYZ))
        {
            result.x = result.X / result.sumXYZ;
            result.y = result.Y / result.sumXYZ;

            result.dominantWavelength = Helpers::dominantWavelength(XYZ{result.X, result.Y, result.Z});
        }
        dsi.reset();

        for (auto &&[wavelength, multiplier] : LuminousEfficiency::data)
        {
            result.luminousEfficiency += getNormalizedIrradiance(wavelength, LuminousEfficiency::step) * multiplier;
        }
        result.lux = result.luminousEfficiency * luxMultiplier;
        dsi.reset();

        for (auto &&[wavelength, multiplier] : ScotopicEfficiency::data)
        {
            result.scotopic += getNormalizedIrradiance(wavelength, ScotopicEfficiency::step) * multiplier;
        }
        result.scotopic *= scotopicMultiplier;
        dsi.reset();

        for (int nm : views::iota(400, 800 + 1))
        {
            constexpr double hcNa = 119.626565582;
            const double wavelength = nm;
            const double irradiance = getNormalizedIrradiance(wavelength);
            const double flux = (irradiance * wavelength) / hcNa;
            // The trapezoid rule on the 1 nm grid: a sample on a band edge counts half in each band it bounds.
            const auto addTo = [nm](double &sum, int from, int to, double value) {
                if (nm >= from && nm <= to)
                    sum += (nm == from || nm == to) ? value / 2.0 : value;
            };
            addTo(result.blueFlux, 400, 500, flux);
            addTo(result.greenFlux, 500, 600, flux);
            addTo(result.redFlux, 600, 700, flux);
            addTo(result.farRedFlux, 700, 800, flux);
            addTo(result.par, 400, 700, irradiance);
        }
        result.ppfd = result.blueFlux + result.greenFlux + result.redFlux;
        dsi.reset();

        AlphaOpicAction::Weights alphaOpic;
        for (ptrdiff_t i = 0; i < g_limitedVisSize; ++i)
        {
            const double irradiance = getNormalizedIrradiance(380.0 + static_cast<double>(i));
            const auto &weights = AlphaOpicAction::data[i];
            alphaOpic.sCone += irradiance * weights.sCone;
            alphaOpic.mCone += irradiance * weights.mCone;
            alphaOpic.lCone += irradiance * weights.lCone;
            alphaOpic.rhodopic += irradiance * weights.rhodopic;
            alphaOpic.melanopic += irradiance * weights.melanopic;
        }
        result.melanopic = alphaOpic.melanopic;
        result.sConeLux = alphaOpic.sCone / efficacyD65.sCone;
        result.mConeLux = alphaOpic.mCone / efficacyD65.mCone;
        result.lConeLux = alphaOpic.lCone / efficacyD65.lCone;
        result.rhodopicLux = alphaOpic.rhodopic / efficacyD65.rhodopic;
        result.melanopicLux = alphaOpic.melanopic / efficacyD65.melanopic;
        dsi.reset();

        const auto visData = views::iota(380) | views::take(g_limitedVisSize) | views::transform([&dsi](double wavelength) {
            return dsi.get(wavelength);
        }) | ranges::to<VisData>();
        dsi.reset();

        tie(result.cct, result.duv) = Ohno2013::computeCCT(visData);

        if (result.cct >= 1000.0)
        {
            Cri::compute(result, visData);
            Tm30::compute(result, visData);
        }
    }

    if (!nearZero(result.lux))
    {
        result.spRatio = result.scotopic / result.lux;
        result.mder = result.melanopicLux / result.lux;
    }

    return result;
}
