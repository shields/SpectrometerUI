// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#include "Tm30.hpp"
#include "Tm30Data.hpp"
#include "CieXyz1931TwoDegData.hpp"
#include "CieXyz1964TenDegData.hpp"
#include "CieDIlluminantData.hpp"
#include "BlackBody.hpp"
#include "DataSeqIterp.hpp"

namespace Tm30 {

// ANSI/IES TM-30-24: color fidelity (Rf) and gamut (Rg) calculations.
// Reference illuminant: Planckian <4000K, blend 4000–5000K, D >5000K.
// Uses CIE 1964 (10°), CIECAM02 and CAM02-UCS to compute Rf and Rg.

// XYZ using CIE 1964 10-degree observer (for colorimetry)
static XYZ spectrumToXYZ_10deg(const VisData &spd)
{
    XYZ xyz;
    for (auto [irradiance, cieXYZ] : views::zip(spd, CieXyz1964TenDegData::dataLimited()))
    {
        xyz.X += irradiance * cieXYZ.X;
        xyz.Y += irradiance * cieXYZ.Y;
        xyz.Z += irradiance * cieXYZ.Z;
    }
    return xyz;
}

// Reference illuminant selection per ANSI/IES TM-30-24 (Planckian / blended / D-series)
static VisData blackBodySpectrum(double T)
{
    VisData spd(g_limitedVisSize);
    for (auto [wavelength, irradiance] : views::zip(views::iota(380), spd))
    {
        irradiance = BlackBody::get(wavelength, T);
    }
    return spd;
}

static double computeY_10deg(const VisData &spd)
{
    double Y = 0.0;
    for (auto [irradiance, cieXYZ] : views::zip(spd, CieXyz1964TenDegData::dataLimited()))
    {
        Y += irradiance * cieXYZ.Y;
    }
    return Y;
}

// Reference illuminant per CIE 2017 / ANSI/IES TM-30-24:
// < 4000K: Planckian
// 4000-5000K: linear blend of normalized Planckian and D-illuminant
// > 5000K: D-illuminant
static VisData referenceIlluminant(double CCT)
{
    if (CCT < 4000.0)
    {
        return blackBodySpectrum(CCT);
    }
    else if (CCT <= 5000.0)
    {
        auto planckian = blackBodySpectrum(CCT);
        auto daylight = CieDIlluminantData::getSpd(CCT);

        // Normalize both to Y=1 using the 10° observer
        const double Y_p = computeY_10deg(planckian);
        const double Y_d = computeY_10deg(daylight);

        if (Y_p > 0.0)
        {
            for (auto &v : planckian)
            {
                v /= Y_p;
            }
        }
        if (Y_d > 0.0)
        {
            for (auto &v : daylight)
            {
                v /= Y_d;
            }
        }

        // Linear blend: m=0 at 4000K, m=1 at 5000K
        const double m = (CCT - 4000.0) / 1000.0;
        VisData result(g_limitedVisSize);
        for (ptrdiff_t i = 0; i < g_limitedVisSize; ++i)
            result[i] = (1.0 - m) * planckian[i] + m * daylight[i];
        return result;
    }
    else
    {
        return CieDIlluminantData::getSpd(CCT);
    }
}

// CIECAM02 forward model and environment computation

// CIECAM02 viewing conditions: F=1.0, c=0.69, Nc=1.0 (average surround)
// L_A=100, Y_b=20, discount_illuminant=true

struct CIECAM02_Result { double J, M, h; };

// CAT02 matrix (forward)
static constexpr double M_CAT02[3][3] = {
    { 0.7328,  0.4296, -0.1624},
    {-0.7036,  1.6975,  0.0061},
    { 0.0030,  0.0136,  0.9834}
};

// Inverse CAT02
static constexpr double M_CAT02_INV[3][3] = {
    { 1.096124, -0.278869,  0.182745},
    { 0.454369,  0.473533,  0.072098},
    {-0.009628, -0.005698,  1.015326}
};

// Hunt-Pointer-Estevez matrix
static constexpr double M_HPE[3][3] = {
    { 0.38971,  0.68898, -0.07868},
    {-0.22981,  1.18340,  0.04641},
    { 0.00000,  0.00000,  1.00000}
};

static void matMul3(const double M[3][3], double x, double y, double z, double &rx, double &ry, double &rz)
{
    rx = M[0][0] * x + M[0][1] * y + M[0][2] * z;
    ry = M[1][0] * x + M[1][1] * y + M[1][2] * z;
    rz = M[2][0] * x + M[2][1] * y + M[2][2] * z;
}

struct CIECAM02_Env
{
    double Aw, Nbb, z, n, Nc, c, FL;
    double D_R, D_G, D_B; // degree of adaptation per channel
};

static CIECAM02_Env computeEnv(XYZ xyzW)
{
    constexpr double F = 1.0;
    constexpr double c = 0.69;
    constexpr double Nc = 1.0;
    constexpr double L_A = 100.0;
    constexpr double Y_b = 20.0;
    constexpr bool discountIlluminant = true;

    // Adaptation degree
    double D;
    if constexpr (discountIlluminant)
        D = 1.0;
    else
        D = F * (1.0 - (1.0 / 3.6) * exp((-L_A - 42.0) / 92.0));

    // Background and chromatic induction factors
    const double k = 1.0 / (5.0 * L_A + 1.0);
    const double k4 = k * k * k * k;
    const double FL = 0.2 * k4 * (5.0 * L_A) + 0.1 * pow(1.0 - k4, 2.0) * cbrt(5.0 * L_A);

    const double n = Y_b / xyzW.Y;
    const double Nbb = 0.725 * pow(1.0 / n, 0.2);
    const double z = 1.48 + sqrt(n);

    // CAT02 transform of white
    double Rw, Gw, Bw;
    matMul3(M_CAT02, xyzW.X, xyzW.Y, xyzW.Z, Rw, Gw, Bw);

    // Degree of adaptation per channel
    const double D_R = D * (xyzW.Y / Rw) + 1.0 - D;
    const double D_G = D * (xyzW.Y / Gw) + 1.0 - D;
    const double D_B = D * (xyzW.Y / Bw) + 1.0 - D;

    // Adapted white in CAT02
    const double Rc = D_R * Rw;
    const double Gc = D_G * Gw;
    const double Bc = D_B * Bw;

    // Convert to Hunt-Pointer-Estevez
    double Rw2, Gw2, Bw2;
    matMul3(M_CAT02_INV, Rc, Gc, Bc, Rw2, Gw2, Bw2);
    double Rwp, Gwp, Bwp;
    matMul3(M_HPE, Rw2, Gw2, Bw2, Rwp, Gwp, Bwp);

    // Non-linear adaptation
    auto adapt = [FL](double x) -> double {
        const double xAbs = abs(x);
        const double p = pow(FL * xAbs / 100.0, 0.42);
        return copysign(400.0 * p / (27.13 + p) + 0.1, x);
    };

    const double Rwpa = adapt(Rwp);
    const double Gwpa = adapt(Gwp);
    const double Bwpa = adapt(Bwp);

    // Achromatic response for white
    const double Aw = (2.0 * Rwpa + Gwpa + (1.0 / 20.0) * Bwpa - 0.305) * Nbb;

    return {Aw, Nbb, z, n, Nc, c, FL, D_R, D_G, D_B};
}

static CIECAM02_Result xyzToCIECAM02(XYZ xyz, const CIECAM02_Env &env)
{
    // CAT02 transform
    double R, G, B;
    matMul3(M_CAT02, xyz.X, xyz.Y, xyz.Z, R, G, B);

    // Chromatic adaptation
    const double Rc = env.D_R * R;
    const double Gc = env.D_G * G;
    const double Bc = env.D_B * B;

    // Convert to HPE
    double R2, G2, B2;
    matMul3(M_CAT02_INV, Rc, Gc, Bc, R2, G2, B2);
    double Rp, Gp, Bp;
    matMul3(M_HPE, R2, G2, B2, Rp, Gp, Bp);

    // Non-linear adaptation
    auto adapt = [&env](double x) -> double {
        const double xAbs = abs(x);
        const double p = pow(env.FL * xAbs / 100.0, 0.42);
        return copysign(400.0 * p / (27.13 + p) + 0.1, x);
    };

    const double Rpa = adapt(Rp);
    const double Gpa = adapt(Gp);
    const double Bpa = adapt(Bp);

    // Opponent color dimensions
    const double a = Rpa - 12.0 * Gpa / 11.0 + Bpa / 11.0;
    const double b = (1.0 / 9.0) * (Rpa + Gpa - 2.0 * Bpa);

    // Hue angle
    double h = atan2(b, a) * 180.0 / numbers::pi;
    if (h < 0.0) h += 360.0;

    // Eccentricity factor and hue composition (not needed for J, M)
    const double hr = h * numbers::pi / 180.0;
    const double et = 0.25 * (cos(hr + 2.0) + 3.8);

    // Achromatic response
    const double A = (2.0 * Rpa + Gpa + (1.0 / 20.0) * Bpa - 0.305) * env.Nbb;

    // Lightness
    const double J = 100.0 * pow(A / env.Aw, env.c * env.z);

    // Chroma
    const double t = (50000.0 / 13.0) * env.Nc * env.Nbb * et * sqrt(a * a + b * b) /
                     (Rpa + Gpa + 21.0 * Bpa / 20.0);

    const double C = pow(t, 0.9) * sqrt(J / 100.0) *
                     pow(1.64 - pow(0.29, env.n), 0.73);

    // Colorfulness
    const double M = C * pow(env.FL, 0.25);

    return {J, M, h};
}

// CAM02-UCS (J',a',b') conversion helper

struct Jpapbp { double Jp, ap, bp; };

static Jpapbp JMh_to_CAM02UCS(double J, double M, double h)
{
    // CAM02-UCS coefficients: KL=1.0, c1=0.007, c2=0.0228
    constexpr double c1 = 0.007;
    constexpr double c2 = 0.0228;

    const double Jp = ((1.0 + 100.0 * c1) * J) / (1.0 + c1 * J);
    const double Mp = (1.0 / c2) * log1p(c2 * M);

    const double hr = h * numbers::pi / 180.0;
    const double ap = Mp * cos(hr);
    const double bp = Mp * sin(hr);

    return {Jp, ap, bp};
}

// From 390 to 770 nm the CIE 224:2017 1 nm CES reflectances are the Sprague (1880) interpolation of
// the 5 nm table. Within 10 nm of either end they differ from it by less than 0.005.

using Reflectance = array<double, g_limitedVisSize>;

static Reflectance spragueInterpolate(const array<double, Tm30Data::CES_N> &y)
{
    constexpr int n = Tm30Data::CES_N;
    constexpr double C[4][6] = {
        { 884, -1960,  3033, -2648,  1080,  -180},
        { 508,  -540,   488,  -367,   144,   -24},
        { -24,   144,  -367,   488,  -540,   508},
        {-180,  1080, -2648,  3033, -1960,   884},
    };
    auto pad = [&](int row, int first) {
        double sum = 0.0;
        for (int k = 0; k < 6; ++k)
            sum += C[row][k] * y[first + k];
        return sum / 209.0;
    };

    array<double, n + 4> r;
    r[0] = pad(0, 0);
    r[1] = pad(1, 0);
    ranges::copy(y, r.begin() + 2);
    r[n + 2] = pad(2, n - 6);
    r[n + 3] = pad(3, n - 6);

    Reflectance result;
    for (int j = 0; j < n; ++j)
    {
        result[5 * j] = y[j];
        if (j == n - 1)
            break;
        const int i = j + 2;
        const double a1 = (2 * r[i - 2] - 16 * r[i - 1] + 16 * r[i + 1] - 2 * r[i + 2]) / 24.0;
        const double a2 = (-r[i - 2] + 16 * r[i - 1] - 30 * r[i] + 16 * r[i + 1] - r[i + 2]) / 24.0;
        const double a3 = (-9 * r[i - 2] + 39 * r[i - 1] - 70 * r[i] + 66 * r[i + 1] - 33 * r[i + 2] + 7 * r[i + 3]) / 24.0;
        const double a4 = (13 * r[i - 2] - 64 * r[i - 1] + 126 * r[i] - 124 * r[i + 1] + 61 * r[i + 2] - 12 * r[i + 3]) / 24.0;
        const double a5 = (-5 * r[i - 2] + 25 * r[i - 1] - 50 * r[i] + 50 * r[i + 1] - 25 * r[i + 2] + 5 * r[i + 3]) / 24.0;
        for (int t = 1; t < 5; ++t)
        {
            const double X = t / 5.0;
            result[5 * j + t] = r[i] + X * (a1 + X * (a2 + X * (a3 + X * (a4 + X * a5))));
        }
    }
    return result;
}

static const Reflectance &cesReflectance(int cesIndex)
{
    static const auto reflectances = [] {
        array<Reflectance, Tm30Data::CES_COUNT> result;
        for (int s = 0; s < Tm30Data::CES_COUNT; ++s)
            result[s] = spragueInterpolate(Tm30Data::CES[s]);
        return result;
    }();
    return reflectances[cesIndex];
}

static VisData cesSPD(const VisData &illuminant, int cesIndex)
{
    return views::zip(cesReflectance(cesIndex), illuminant) | views::transform([](auto &&zipped) {
        auto &&[reflectance, ill] = zipped;
        return reflectance * ill;
    }) | ranges::to<VisData>();
}

// Convert CAM02-UCS ΔE to Rf (fidelity index)

static double deltaE_to_Rf(double deltaE)
{
    // Rf = 10 * ln(1 + exp((100 - 6.73 * deltaE) / 10))
    constexpr double cf = 6.73;
    return 10.0 * log1p(exp((100.0 - cf * deltaE) / 10.0));
}

// Compute Rg (gamut index) from 16-bin a'b' polygon area ratio

static double polygonArea(const array<pair<double, double>, 16> &pts)
{
    // Shoelace formula for polygon area
    double area = 0.0;
    for (int i = 0; i < 16; ++i)
    {
        const int j = (i + 1) % 16;
        area += pts[i].first * pts[j].second;
        area -= pts[j].first * pts[i].second;
    }
    return abs(area) * 0.5;
}

static_assert(Tm30Data::CES_COUNT == SAMPLE_COUNT);

optional<Details> analyze(const VisData &testSpd, double CCT)
{
    auto refSpd = referenceIlluminant(CCT);

    const double Y_test = computeY_10deg(testSpd);
    const double Y_ref = computeY_10deg(refSpd);
    if (Y_test <= 0.0 || Y_ref <= 0.0)
    {
        return nullopt;
    }

    const double k_test = 100.0 / Y_test;
    const double k_ref = 100.0 / Y_ref;

    Details details;
    VisData &testNorm = details.test;
    testNorm.resize(g_limitedVisSize);
    for (ptrdiff_t i = 0; i < g_limitedVisSize; ++i)
    {
        testNorm[i] = testSpd[i] * k_test;
    }

    for (auto &v : refSpd)
    {
        v *= k_ref;
    }

    // White point XYZ (10-degree) for CIECAM02
    const XYZ xyzW_test = spectrumToXYZ_10deg(testNorm);
    const XYZ xyzW_ref = spectrumToXYZ_10deg(refSpd);

    const CIECAM02_Env envTest = computeEnv(xyzW_test);
    const CIECAM02_Env envRef = computeEnv(xyzW_ref);

    // For each CES, compute XYZ under test & reference, then CIECAM02 → CAM02-UCS
    double sumDeltaE = 0.0;

    array<Entry, BIN_COUNT> sumTest{}, sumRef{};
    array<double, BIN_COUNT> binSumDeltaE{};
    auto &binCount = details.binCount;
    for (int s = 0; s < Tm30Data::CES_COUNT; ++s)
    {
        // CES under test illuminant
        const auto cesTestSpd = cesSPD(testNorm, s);
        const XYZ xyzTest = spectrumToXYZ_10deg(cesTestSpd);
        const CIECAM02_Result camTest = xyzToCIECAM02(xyzTest, envTest);
        const Jpapbp ucsTest = JMh_to_CAM02UCS(camTest.J, camTest.M, camTest.h);

        // CES under reference illuminant
        const auto cesRefSpd = cesSPD(refSpd, s);
        const XYZ xyzRef = spectrumToXYZ_10deg(cesRefSpd);
        const CIECAM02_Result camRef = xyzToCIECAM02(xyzRef, envRef);
        const Jpapbp ucsRef = JMh_to_CAM02UCS(camRef.J, camRef.M, camRef.h);

        // ΔE in CAM02-UCS
        const double dJp = ucsTest.Jp - ucsRef.Jp;
        const double dap = ucsTest.ap - ucsRef.ap;
        const double dbp = ucsTest.bp - ucsRef.bp;
        const double dE = sqrt(dJp * dJp + dap * dap + dbp * dbp);
        sumDeltaE += dE;
        details.rfCes[s] = deltaE_to_Rf(dE);
        details.referenceHue[s] = camRef.h;

        const int bin = static_cast<int>(floor(camRef.h / 22.5)) % BIN_COUNT;
        binSumDeltaE[bin] += dE;
        binCount[bin]++;
        sumTest[bin].first += ucsTest.ap;
        sumTest[bin].second += ucsTest.bp;
        sumRef[bin].first += ucsRef.ap;
        sumRef[bin].second += ucsRef.bp;
    }

    details.rf = deltaE_to_Rf(sumDeltaE / Tm30Data::CES_COUNT);

    constexpr double nan = numeric_limits<double>::quiet_NaN();
    auto &avgTest = details.testAverages;
    auto &avgRef = details.referenceAverages;
    for (int bin = 0; bin < BIN_COUNT; ++bin)
    {
        const int n = binCount[bin];
        details.rfHj[bin] = deltaE_to_Rf(n > 0 ? binSumDeltaE[bin] / n : 0.0);
        if (n == 0)
        {
            details.rcsHj[bin] = details.rhsHj[bin] = nan;
            details.cvgReference[bin] = details.cvgTest[bin] = {nan, nan};
            continue;
        }

        avgTest[bin] = {sumTest[bin].first / n, sumTest[bin].second / n};
        avgRef[bin] = {sumRef[bin].first / n, sumRef[bin].second / n};

        const double norm = hypot(avgRef[bin].first, avgRef[bin].second);
        const double theta = (22.5 * bin + 11.25) * numbers::pi / 180.0;
        const double da = avgTest[bin].first - avgRef[bin].first;
        const double db = avgTest[bin].second - avgRef[bin].second;
        details.rcsHj[bin] = 100.0 * (da * cos(theta) + db * sin(theta)) / norm;
        details.rhsHj[bin] = (-da * sin(theta) + db * cos(theta)) / norm;

        const double center = (22.5 * bin + 11.25) * numbers::pi / 180.0;
        details.cvgReference[bin] = {cos(center), sin(center)};
        details.cvgTest[bin] = {cos(center) + da / norm, sin(center) + db / norm};
    }

    const double areaTest = polygonArea(avgTest);
    const double areaRef = polygonArea(avgRef);
    details.rg = (areaRef > 0.0) ? 100.0 * areaTest / areaRef : 0.0;

    details.designIntent = designIntent(details.rf, details.rg, details.rcsHj[0], binCount[0] > 0 ? details.rfHj[0] : nan);

    details.reference = std::move(refSpd);
    return details;
}

DesignIntent designIntent(double rf, double rg, double rcsH1, double rfH1)
{
    const double rfR = round(rf), rgR = round(rg), rcsR = round(rcsH1), rfH1R = round(rfH1);
    DesignIntent result;
    // Each list runs from level 1 to level 3; the best level met wins.
    const auto best = [](initializer_list<bool> met) {
        int level = 1;
        for (bool ok : met)
        {
            if (ok)
                return level;
            ++level;
        }
        return 0;
    };
    result.preference = best({
        rfR >= 78 && rgR >= 95 && rcsR >= -1 && rcsR < 15,
        rfR >= 75 && rgR >= 92 && rcsR >= -7 && rcsR < 19,
        rfR >= 70 && rgR >= 89 && rcsR >= -12 && rcsR < 23,
    });
    result.vividness = best({
        rgR >= 118 && rcsR >= 15,
        rgR >= 110 && rcsR >= 6,
        rgR >= 100 && rcsR >= 0,
    });
    result.fidelity = best({
        rfR >= 95,
        rfR >= 90 && rfH1R >= 90,
        rfR >= 85 && rfH1R >= 85,
    });
    return result;
}

void compute(Analysis &analysis, const VisData &testSpd)
{
    const auto details = analyze(testSpd, analysis.cct);
    if (!details)
    {
        return;
    }

    analysis.tm30Rf = details->rf;
    analysis.tm30Rg = details->rg;
    analysis.tm30Rfi.assign(details->rfHj.cbegin(), details->rfHj.cend());
    analysis.tm30TestBins = details->testAverages;
    analysis.tm30ReferenceBins = details->referenceAverages;
}

Rgb barColor(int bin)
{
    static constexpr array<Rgb, BIN_COUNT> colors{{
        {163, 92, 96}, {204, 118, 94}, {204, 129, 69}, {216, 172, 98}, {172, 153, 89}, {145, 158, 93},
        {102, 139, 94}, {97, 178, 144}, {123, 186, 166}, {41, 122, 126}, {85, 120, 141}, {112, 138, 178},
        {152, 140, 170}, {115, 88, 119}, {143, 102, 130}, {186, 122, 142},
    }};
    return colors.at(size_t(bin));
}

Rgb vectorColor(int bin)
{
    static constexpr array<Rgb, BIN_COUNT> colors{{
        {230, 40, 40}, {231, 75, 75}, {251, 129, 46}, {255, 181, 41}, {203, 202, 70}, {126, 185, 76},
        {65, 192, 109}, {0, 156, 124}, {22, 188, 176}, {0, 164, 191}, {0, 133, 195}, {59, 98, 170},
        {69, 104, 174}, {106, 78, 133}, {157, 105, 161}, {167, 79, 129},
    }};
    return colors.at(size_t(bin));
}

Rgb surfaceColor(const VisData &reflectance)
{
    static const VisData d65 = CieDIlluminantData::getSpd(6504.0);
    static const double whiteY = CieXyz1931TwoDegData::getXyzFromSpdLimited(d65).Y;
    auto encode = [](double linear) {
        const double v = clamp(linear, 0.0, 1.0);
        const double srgb = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1.0 / 2.4) - 0.055;
        return static_cast<uint8_t>(lround(srgb * 255.0));
    };
    const auto reflected = views::zip(reflectance, d65) | views::transform([](auto &&zipped) {
        return get<0>(zipped) * get<1>(zipped);
    }) | ranges::to<VisData>();
    const XYZ xyz = CieXyz1931TwoDegData::getXyzFromSpdLimited(reflected);
    const double X = xyz.X / whiteY, Y = xyz.Y / whiteY, Z = xyz.Z / whiteY;
    return {
        encode(3.2404542 * X - 1.5371385 * Y - 0.4985314 * Z),
        encode(-0.9692660 * X + 1.8760108 * Y + 0.0415560 * Z),
        encode(0.0556434 * X - 0.2040259 * Y + 1.0572252 * Z),
    };
}

const array<Rgb, SAMPLE_COUNT> &sampleColors()
{
    static const array<Rgb, SAMPLE_COUNT> colors = [] {
        array<Rgb, SAMPLE_COUNT> result;
        for (int s = 0; s < SAMPLE_COUNT; ++s)
            result[s] = surfaceColor(cesReflectance(s) | ranges::to<VisData>());
        return result;
    }();
    return colors;
}

}
