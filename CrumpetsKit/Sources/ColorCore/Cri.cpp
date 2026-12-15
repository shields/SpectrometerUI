// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-License-Identifier: BSD-3-Clause

#include "Cri.hpp"
#include <numeric>
#include "CriData.hpp"
#include "CieXyz1931TwoDegData.hpp"
#include "CieDIlluminantData.hpp"
#include "BlackBody.hpp"
#include "DataSeqIterp.hpp"
#include "Helpers.hpp"
#include "Ohno2013.hpp"

namespace Cri {

using namespace Helpers;

struct UV
{
    double u, v;
};

// Interpolate TCS reflectance from 5 nm samples to 1 nm and apply the illuminant
static VisData tcsSPD(const VisData &illuminant, int tcsIndex)
{
#if 0 // Unavailable in libc++
    const auto rfl = views::zip(views::iota(380) | views::take(g_limitedVisSize) | views::stride(5), TCS[tcsIndex]);
#else
    constexpr int step = 5;
    const auto rfl = views::zip(views::iota(0, (g_limitedVisSize + step - 1) / step) | views::transform([](auto i){return 380 + (i * step);}), CriData::TCS[tcsIndex]);
#endif
    DataSeqIterp dsiRfl(rfl);
    return views::zip(views::iota(380), illuminant) | views::transform([&dsiRfl](auto &&zipped) {
        auto &&[wavelength, ill] = zipped;
        return dsiRfl.get(wavelength) * ill;
    }) | ranges::to<VisData>();
}

// Von Kries chromatic adaptation (CIE 13.3-1995): adapt sample chromaticity to the reference white
static UV vonKriesAdapt(UV tcs, UV test, UV ref)
{
    // Intermediate (c, d) coordinates per CIE 13.3-1995
    auto cd = [](UV uv) -> pair<double, double> {
        const double c = (4.0 - uv.u - 10.0 * uv.v) / uv.v;
        const double d = (1.708 * uv.v + 0.404 - 1.481 * uv.u) / uv.v;
        return {c, d};
    };

    const auto [cT, dT] = cd(test);
    const auto [cR, dR] = cd(ref);
    const auto [ci, di] = cd(tcs);

    const double ratio_c = cR / cT;
    const double ratio_d = dR / dT;

    // Adapted chromaticity in CIE 1960 UCS
    const double denom = 16.518 + 1.481 * ratio_c * ci - ratio_d * di;
    const double u_a   = (10.872 + 0.404 * ratio_c * ci - 4.0 * ratio_d * di) / denom;
    const double v_a   = 5.520 / denom;
    return {u_a, v_a};
}

// Convert values to CIE 1964 W*U*V* (legacy CRI colour space)

struct WUV { double W, U, V; };

static WUV toWUV(double Y, UV uv, UV white)
{
    const double W = 25.0 * cbrt(Y) - 17.0;
    const double U = 13.0 * W * (uv.u - white.u);
    const double V = 13.0 * W * (uv.v - white.v);
    return {W, U, V};
}

// CRI (CIE 13.3-1995): compute Ri/Ra using Ohno 2013 CCT, von Kries adaptation and W*U*V* ΔE
void compute(Analysis &analysis, const VisData &testSpd)
{
    // XYZ of test source and get CCT
    const XYZ xyzTest = CieXyz1931TwoDegData::getXyzFromSpdLimited(testSpd);
    if (xyzTest.Y <= 0.0)
    {
        return;
    }

    // Get (u, v) in CIE 1960 UCS
    const auto [u_test, v_test] = xyzToUV1960(xyzTest);

    const auto CCT = Ohno2013::computeCCT(testSpd).first;
    if (!(CCT >= 1000.0 && CCT <= 100000.0))
    {
        return;
    }

    // Reference illuminant
    const auto refSPD = (CCT < 5000.0) ? BlackBody::getViewLimited(CCT) | ranges::to<VisData>() : CieDIlluminantData::getSpd(CCT);

    // White-point (u, v) for chromatic adaptation
    const XYZ xyzRef = CieXyz1931TwoDegData::getXyzFromSpdLimited(refSPD);
    const auto [u_ref, v_ref] = xyzToUV1960(xyzRef);

    const UV uvTest = {u_test, v_test};
    const UV uvRef = {u_ref, v_ref};

    // For each TCS sample compute ΔE using W*U*V* and Ri
    // CIE 1995 method using von Kries chromatic adaptation

    for (int s = 0; s < CriData::TCS_COUNT; ++s)
    {
        // XYZ of TCS under test illuminant
        const auto tcsTestSPD = tcsSPD(testSpd, s);
        const XYZ xyzTi_raw = CieXyz1931TwoDegData::getXyzFromSpdLimited(tcsTestSPD);

        // Get (u, v) and Y for TCS under test illuminant
        const auto [u_tcs_test, v_tcs_test] = xyzToUV1960(xyzTi_raw);
        const UV uvTcsTest = {u_tcs_test, v_tcs_test};

        // Y relative to illuminant (luminance factor * 100)
        const double Y_test = xyzTi_raw.Y / xyzTest.Y * 100.0;

        // Von Kries chromatic adaptation
        const UV uvTcsAdapted = vonKriesAdapt(uvTcsTest, uvTest, uvRef);

        // Convert to W*U*V* (test sample, adapted)
        const WUV wuvTest = toWUV(Y_test, uvTcsAdapted, uvRef);

        // XYZ of TCS under reference illuminant
        const auto tcsRefSPD = tcsSPD(refSPD, s);
        const XYZ xyzRi_raw = CieXyz1931TwoDegData::getXyzFromSpdLimited(tcsRefSPD);

        // Get (u, v) and Y for TCS under reference illuminant
        const auto [u_tcs_ref, v_tcs_ref] = xyzToUV1960(xyzRi_raw);
        const UV uvTcsRef = {u_tcs_ref, v_tcs_ref};

        // Y relative to illuminant
        const double Y_ref = xyzRi_raw.Y / xyzRef.Y * 100.0;

        // Convert to W*U*V* (reference sample, no adaptation needed)
        const WUV wuvRef = toWUV(Y_ref, uvTcsRef, uvRef);

        // Euclidean distance in W*U*V* space (ΔE)
        const double dU = wuvTest.U - wuvRef.U;
        const double dV = wuvTest.V - wuvRef.V;
        const double dW = wuvTest.W - wuvRef.W;
        const double dE = sqrt(dU * dU + dV * dV + dW * dW);

        // Ri = 100 - 4.6 * dE (CIE 13.3-1995)
        analysis.R.push_back(100.0 - 4.6 * dE);
    }

    // Ra = mean of R1–R8
    analysis.Ra = accumulate(analysis.R.cbegin(), analysis.R.cbegin() + 8, 0.0) / 8.0;
}

}
