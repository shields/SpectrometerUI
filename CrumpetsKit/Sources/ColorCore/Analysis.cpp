// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#include "Analysis.hpp"
#include "Helpers.hpp"
#include "Cri.hpp"
#include "Tm30.hpp"
#include "Ohno2013.hpp"
#include "DataSeqIterp.hpp"
#include "BlueLightHazardData.hpp"
#include "LuminousEfficiencyData.hpp"
#include "MelanopicActionData.hpp"
#include "ErythemalActionData.hpp"
#include "VitaminDActionData.hpp"
#include "CieXyz1931TwoDegData.hpp"
#include "ScotopicEfficiencyData.hpp"

Analysis analyze(const Measurement &measurement)
{
    constexpr double luxMultiplier = 683.002;
    constexpr double scotopicMultiplier = 1700.06;
    constexpr double melanopicLuxMultiplier = 1.1038848;
    constexpr double uviMultiplier = 40.0;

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

        for (double wavelength : views::iota(400, 700 + 1))
        {
            constexpr double hcNa = 119.626565582;
            const double irradiance = getNormalizedIrradiance(wavelength);
            result.par += irradiance;
            result.ppfd += (irradiance * wavelength) / hcNa;
        }
        dsi.reset();

        for (auto &&[wavelength, multiplier] : BlueLightHazard::data)
        {
            result.eb += getNormalizedIrradiance(wavelength, BlueLightHazard::step) * multiplier;
        }
        dsi.reset();

        for (auto &&[wavelength, multiplier] : MelanopicAction::data)
        {
            result.melanopic += getNormalizedIrradiance(wavelength, MelanopicAction::step) * multiplier;
        }
        result.melanopicLux = result.melanopic * luxMultiplier * melanopicLuxMultiplier;
        dsi.reset();

        for (auto &&[wavelength, multiplier] : ErythemalAction::data)
        {
            result.uvi += getNormalizedIrradiance(wavelength, ErythemalAction::step) * multiplier;
        }
        result.uvi *= uviMultiplier;
        dsi.reset();

        for (auto &&[wavelength, multiplier] : VitaminDAction::data)
        {
            result.vitaminD += getNormalizedIrradiance(wavelength, VitaminDAction::step) * multiplier;
        }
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

    if (!nearZero(result.luminousEfficiency))
    {
        result.melanopicRatio = result.melanopic / result.luminousEfficiency;
        result.blueRatio = result.eb / result.luminousEfficiency;
    }
    if (!nearZero(result.lux))
    {
        result.spRatio = result.scotopic / result.lux;
        result.mder = result.melanopicLux / result.lux;
    }

    return result;
}
