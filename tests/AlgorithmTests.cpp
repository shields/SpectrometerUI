// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-License-Identifier: BSD-3-Clause

#include "AlgorithmTests.hpp"

#include <CieDIlluminantData.hpp>
#include <CieXyz1931TwoDegData.hpp>
#include <BlackBody.hpp>
#include <Helpers.hpp>
#include <Metrics.hpp>
#include <Cri.hpp>
#include <DataSeqIterp.hpp>
#include <Ohno2013.hpp>
#include <SpdData.hpp>
#include <Tm30.hpp>
#include <Tm30Report.hpp>

static bool loadSpectrumCsv(const QString &path, int valueColumn, VisData &out)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return false;

    QTextStream in(&file);
    Data samples;
    samples.reserve(512);

    const QRegularExpression delimiter(u"[,\\s]+"_s);
    while (!in.atEnd())
    {
        const QString line = in.readLine().trimmed();
        if (line.isEmpty())
            continue;

        const QStringList parts = line.split(delimiter, Qt::SkipEmptyParts);
        if (parts.size() <= valueColumn)
            return false;

        bool ok = false;
        const double wavelength = parts[0].toDouble(&ok);
        if (!ok)
            return false;

        const double value = parts[valueColumn].toDouble(&ok);
        if (!ok)
            return false;

        samples.push_back(Entry{wavelength, value});
    }

    if (samples.size() < 2)
        return false;

    if (samples.front().first > 380.0)
    {
        const auto [wl0, val0] = samples[0];
        const auto [wl1, val1] = samples[1];
        const double slope = (val1 - val0) / (wl1 - wl0);
        samples.insert(samples.begin(), Entry{380.0, val0 + slope * (380.0 - wl0)});
    }
    if (samples.back().first < 780.0)
    {
        const auto [wl0, val0] = samples[samples.size() - 2];
        const auto [wl1, val1] = samples.back();
        const double slope = (val1 - val0) / (wl1 - wl0);
        samples.push_back(Entry{780.0, val1 + slope * (780.0 - wl1)});
    }

    out.resize(g_limitedVisSize);
    DataSeqIterp dsi(samples);
    for (int nm = 380; nm < 380 + int(g_limitedVisSize); ++nm)
    {
        out[nm - 380] = dsi.get(nm);
    }

    return true;
}

static const VisData *sampleForName(const QString &sample, const VisData &led1, const VisData &led9, const VisData &sun)
{
    if (sample == u"LED1"_s)
        return &led1;
    if (sample == u"LED9"_s)
        return &led9;
    if (sample == u"Sun"_s)
        return &sun;
    return nullptr;
}

static void compareNear(double actual, double expected, double tolerance, const char *actualExpr, const char *expectedExpr)
{
    QVERIFY2(abs(actual - expected) <= tolerance,
             qPrintable(u"%1=%2 differs from %3=%4 by more than %5"_s
                            .arg(QString::fromLatin1(actualExpr))
                            .arg(actual, 0, 'g', 15)
                            .arg(QString::fromLatin1(expectedExpr))
                            .arg(expected, 0, 'g', 15)
                            .arg(tolerance, 0, 'g', 15)));
}

#define COMPARE_NEAR(actual, expected, tol) compareNear((actual), (expected), (tol), #actual, #expected)

static bool runPythonReference(const QString &script, const QString &stdinText, QString &stdoutText)
{
    QProcess process;
    process.start(u"python3"_s, {u"-c"_s, script});
    if (!process.waitForStarted())
        return false;
    if (!stdinText.isEmpty())
        process.write(stdinText.toUtf8());
    process.closeWriteChannel();
    if (!process.waitForFinished())
        return false;
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0)
        return false;

    stdoutText = QString::fromUtf8(process.readAllStandardOutput()).trimmed();
    return true;
}

static bool referenceCctDuvFromSpectrum(const VisData &spd, double &cct, double &duv)
{
    QString csv;
    csv.reserve(spd.size() * 16);
    for (size_t i = 0; i < spd.size(); ++i)
    {
        csv += QString::number(380 + i);
        csv += u","_s;
        csv += QString::number(spd[i], 'g', 17);
        csv += u"\n"_s;
    }

    QString out;
    const QString script =
        u"import sys, io, numpy as np, colour\n"_s
        u"csv = sys.stdin.read()\n"_s
        u"data = np.loadtxt(io.StringIO(csv), delimiter=',')\n"_s
        u"sd = colour.SpectralDistribution(data[:, 1], data[:, 0])\n"_s
        u"cmfs = colour.MSDS_CMFS['CIE 1931 2 Degree Standard Observer'].copy().align(colour.SpectralShape(360, 830, 1))\n"_s
        u"XYZ = colour.colorimetry.msds_to_XYZ_integration(sd, cmfs=cmfs, shape=colour.SpectralShape(380, 780, 1))\n"_s
        u"res = colour.temperature.XYZ_to_CCT_Ohno2013(XYZ, start=1000, end=100000, spacing=1.001)\n"_s
        u"print(f'{res[0]:.12f} {res[1]:.12f}')\n"_s;

    if (!runPythonReference(script, csv, out))
        return false;

    const auto parts = out.split(QRegularExpression(u"\\s+"_s), Qt::SkipEmptyParts);
    if (parts.size() != 2)
        return false;

    bool ok = false;
    cct = parts[0].toDouble(&ok);
    if (!ok)
        return false;
    duv = parts[1].toDouble(&ok);
    return ok;
}

static bool referenceDominantWavelength(const XYZ &xyz, double &wavelength)
{
    const double sum = xyz.X + xyz.Y + xyz.Z;
    const double x = qFuzzyIsNull(sum) ? 0.0 : xyz.X / sum;
    const double y = qFuzzyIsNull(sum) ? 0.0 : xyz.Y / sum;

    const QString script =
        u"import sys\n"_s
        u"import numpy as np\n"_s
        u"import colour\n"_s
        u"xy = np.array([float(sys.argv[1]), float(sys.argv[2])])\n"_s
        u"xy_n = np.array([1/3, 1/3])\n"_s
        u"wl, xy_wl, xy_cw = colour.dominant_wavelength(xy, xy_n)\n"_s
        u"print(f'{wl:.12f}')\n"_s;

    QString out;
    QProcess process;
    process.start(u"python3"_s, {u"-c"_s, script, QString::number(x, 'g', 17), QString::number(y, 'g', 17)});
    if (!process.waitForFinished())
        return false;
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0)
        return false;

    bool ok = false;
    wavelength = QString::fromUtf8(process.readAllStandardOutput()).trimmed().toDouble(&ok);
    return ok;
}

static bool referenceCri(const VisData &spd, double &ra, vector<double> &rValues)
{
    QString csv;
    csv.reserve(spd.size() * 16);
    for (size_t i = 0; i < spd.size(); ++i)
    {
        csv += QString::number(380 + i);
        csv += u","_s;
        csv += QString::number(spd[i], 'g', 17);
        csv += u"\n"_s;
    }

    QString out;
    const QString script =
        u"import sys, numpy as np, colour, tempfile\n"_s
        u"from colour import SpectralDistribution\n"_s
        u"csv = sys.stdin.read()\n"_s
        u"tmp = tempfile.NamedTemporaryFile(delete=False, suffix='.csv')\n"_s
        u"tmp.write(csv.encode('utf-8'))\n"_s
        u"tmp.close()\n"_s
        u"data = np.loadtxt(tmp.name, delimiter=',')\n"_s
        u"sd = SpectralDistribution(data[:, 1], data[:, 0])\n"_s
        u"res = colour.quality.colour_rendering_index(sd, additional_data=True)\n"_s
        u"vals = [res.Q_a] + [res.Q_as[i].Q_a for i in range(1, 15)]\n"_s
        u"print(' '.join(f'{v:.12f}' for v in vals))\n"_s;

    if (!runPythonReference(script, csv, out))
        return false;
    const auto parts = out.split(QRegularExpression(u"\\s+"_s), Qt::SkipEmptyParts);
    if (parts.size() != 15)
        return false;

    bool ok = false;
    ra = parts[0].toDouble(&ok);
    if (!ok)
        return false;
    rValues.resize(14);
    for (int i = 0; i < 14; ++i)
    {
        rValues[i] = parts[i + 1].toDouble(&ok);
        if (!ok)
            return false;
    }
    return true;
}

struct Tm30Reference
{
    double rf = 0.0;
    double rg = 0.0;
    double cct = 0.0;
    double duv = 0.0;
    array<double, Tm30::BIN_COUNT> rfHj{};
    array<double, Tm30::BIN_COUNT> rcsHj{};
    array<double, Tm30::BIN_COUNT> rhsHj{};
    array<double, Tm30::SAMPLE_COUNT> rfCes{};
    array<double, Tm30::SAMPLE_COUNT> referenceHue{};
    array<Entry, Tm30::BIN_COUNT> cvgReference{};
    array<Entry, Tm30::BIN_COUNT> cvgTest{};
};

static optional<Tm30Reference> referenceTm30(const VisData &spd)
{
    QString csv;
    csv.reserve(spd.size() * 16);
    for (size_t i = 0; i < spd.size(); ++i)
    {
        csv += QString::number(380 + i);
        csv += u","_s;
        csv += QString::number(spd[i], 'g', 17);
        csv += u"\n"_s;
    }

    QString out;
    const QString script =
        u"import sys, numpy as np, colour\n"_s
        u"data = np.loadtxt(sys.stdin, delimiter=',')\n"_s
        u"sd = colour.SpectralDistribution(data[:, 1], data[:, 0])\n"_s
        u"res = colour.quality.colour_fidelity_index(sd, additional_data=True, method='ANSI/IES TM-30-18')\n"_s
        u"h = res.colorimetry_data[1].JMh[:, 2]\n"_s
        u"hues = np.radians([np.mean(h[res.bins == j]) for j in range(16)])\n"_s
        u"ref = np.column_stack([np.cos(hues), np.sin(hues)])\n"_s
        u"test = ref + (res.averages_test - res.averages_reference) / res.average_norms[:, None]\n"_s
        u"vals = [res.R_f, res.R_g, res.CCT, res.D_uv, *res.R_fs, *res.R_cs, *res.R_hs, *res.R_s, *h, *ref.ravel(), *test.ravel()]\n"_s
        u"print(' '.join(f'{v:.12f}' for v in vals))\n"_s;

    if (!runPythonReference(script, csv, out))
        return nullopt;
    const auto parts = out.split(QRegularExpression(u"\\s+"_s), Qt::SkipEmptyParts);
    if (parts.size() != 4 + 3 * Tm30::BIN_COUNT + 2 * Tm30::SAMPLE_COUNT + 4 * Tm30::BIN_COUNT)
        return nullopt;

    ptrdiff_t next = 0;
    bool ok = true;
    auto take = [&] {
        bool parsed = false;
        const double value = parts[next++].toDouble(&parsed);
        ok = ok && parsed;
        return value;
    };
    Tm30Reference reference;
    reference.rf = take();
    reference.rg = take();
    reference.cct = take();
    reference.duv = take();
    for (auto *values : {&reference.rfHj, &reference.rcsHj, &reference.rhsHj})
        ranges::generate(*values, take);
    ranges::generate(reference.rfCes, take);
    ranges::generate(reference.referenceHue, take);
    for (auto *points : {&reference.cvgReference, &reference.cvgTest})
        ranges::generate(*points, [&] { return Entry{take(), take()}; });
    if (!ok)
        return nullopt;
    return reference;
}

static void seedCctDuv(SpdData &spdData, const VisData &spd)
{
    const auto [cct, duv] = Ohno2013::computeCCT(spd);
    spdData.cct = cct;
    spdData.duv = duv;
}

enum class GeneratedSpectrumKind
{
    BlackBody,
    Daylight,
};

static VisData generatedSpectrum(GeneratedSpectrumKind kind, double cct)
{
    switch (kind)
    {
        case GeneratedSpectrumKind::BlackBody:
            return BlackBody::getViewLimited(cct) | ranges::to<VisData>();
        case GeneratedSpectrumKind::Daylight:
            return CieDIlluminantData::getSpd(cct);
    }
    return VisData();
}

void AlgorithmTests::initTestCase()
{
    QVERIFY2(loadSpectrumCsv(u":/CIE_illum_LEDs_1nm.csv"_s, 1, m_led1), qPrintable(u"failed to load LED1 CSV resource"_s));
    QVERIFY2(loadSpectrumCsv(u":/CIE_illum_LEDs_1nm.csv"_s, 9, m_led9), qPrintable(u"failed to load LED9 CSV resource"_s));
    QVERIFY2(loadSpectrumCsv(u":/Sun.csv"_s, 1, m_sun), qPrintable(u"failed to load Sun CSV resource"_s));
    m_zero.resize(g_limitedVisSize, 0.0);
}

void AlgorithmTests::cctDuv_data()
{
    QTest::addColumn<QString>("sample");

    QTest::newRow("LED1") << u"LED1"_s;
    QTest::newRow("LED9") << u"LED9"_s;
    QTest::newRow("Sun") << u"Sun"_s;
}

void AlgorithmTests::cctDuv()
{
    QFETCH(QString, sample);

    const VisData *spd = sampleForName(sample, m_led1, m_led9, m_sun);
    QVERIFY2(spd != nullptr, qPrintable(u"unknown sample"_s));
    const auto [cct, duv] = Ohno2013::computeCCT(*spd);
    double cctBack = 0.0;
    double duvBack = 0.0;
    QVERIFY2(referenceCctDuvFromSpectrum(*spd, cctBack, duvBack), qPrintable(u"python reference failed"_s));
    COMPARE_NEAR(cct, cctBack, 0.05);
    COMPARE_NEAR(duv, duvBack, 2e-5);
}

void AlgorithmTests::blackBodyCctDuv_data()
{
    QTest::addColumn<double>("temperature");

    QTest::newRow("2500K") << 2500.0;
    QTest::newRow("3000K") << 3000.0;
    QTest::newRow("4000K") << 4000.0;
    QTest::newRow("20000K") << 20000.0;
    QTest::newRow("50000K") << 50000.0;
}

void AlgorithmTests::blackBodyCctDuv()
{
    QFETCH(double, temperature);

    const VisData spd = BlackBody::getViewLimited(temperature) | ranges::to<VisData>();
    const auto [cct, duv] = Ohno2013::computeCCT(spd);
    double cctBack = 0.0;
    double duvBack = 0.0;
    QVERIFY2(referenceCctDuvFromSpectrum(spd, cctBack, duvBack), qPrintable(u"python black body reference failed"_s));

    COMPARE_NEAR(cct, cctBack, 1.0);
    COMPARE_NEAR(duv, duvBack, 1e-5);
}

void AlgorithmTests::daylightCctDuv_data()
{
    QTest::addColumn<double>("temperature");

    QTest::newRow("4000K") << 4000.0;
    QTest::newRow("5000K") << 5000.0;
    QTest::newRow("6500K") << 6500.0;
    QTest::newRow("20000K") << 20000.0;
    QTest::newRow("50000K") << 50000.0;
}

void AlgorithmTests::daylightCctDuv()
{
    QFETCH(double, temperature);

    const VisData spd = CieDIlluminantData::getSpd(temperature);
    const auto [cct, duv] = Ohno2013::computeCCT(spd);
    double cctBack = 0.0;
    double duvBack = 0.0;
    QVERIFY2(referenceCctDuvFromSpectrum(spd, cctBack, duvBack), qPrintable(u"python daylight reference failed"_s));

    COMPARE_NEAR(cct, cctBack, 1.0);
    COMPARE_NEAR(duv, duvBack, 1e-5);
    QVERIFY2(duvBack > 0.0, qPrintable(u"daylight DUV reference should be positive"_s));
}

void AlgorithmTests::zeroSpectrum()
{
    const auto [cct, duv] = Ohno2013::computeCCT(m_zero);
    QVERIFY2(qFuzzyIsNull(cct), qPrintable(u"zero spectrum CCT should be disabled"_s));
    QCOMPARE(duv, 0.0);

    SpdData spdData;
    seedCctDuv(spdData, m_zero);
    Cri::compute(spdData, m_zero);
    Tm30::compute(spdData, m_zero);
    QVERIFY(spdData.R.empty());
    QVERIFY(spdData.tm30Rfi.empty());
}

void AlgorithmTests::dominantWavelength_data()
{
    QTest::addColumn<QString>("sample");

    QTest::newRow("LED1") << u"LED1"_s;
    QTest::newRow("LED9") << u"LED9"_s;
    QTest::newRow("Sun") << u"Sun"_s;
}

void AlgorithmTests::dominantWavelength()
{
    QFETCH(QString, sample);
    const VisData *spd = sampleForName(sample, m_led1, m_led9, m_sun);
    QVERIFY2(spd != nullptr, qPrintable(u"unknown sample"_s));

    const XYZ xyz = CieXyz1931TwoDegData::getXyzFromSpdLimited(*spd);
    double expected = 0.0;
    QVERIFY2(referenceDominantWavelength(xyz, expected), qPrintable(u"python dominant wavelength reference failed"_s));

    const double actual = Helpers::dominantWavelength(xyz);
    COMPARE_NEAR(actual, expected, 1e-6);
}

void AlgorithmTests::cieDSeries_data()
{
    QTest::addColumn<double>("cct");

    QTest::newRow("4000K") << 4000.0;
    QTest::newRow("5000K") << 5000.0;
    QTest::newRow("6500K") << 6500.0;
}

void AlgorithmTests::cieDSeries()
{
    QFETCH(double, cct);

    const QString script =
        u"import sys\n"_s
        u"import colour\n"_s
        u"cct = float(sys.argv[1])\n"_s
        u"xy = colour.temperature.CCT_to_xy_CIE_D(cct)\n"_s
        u"sd = colour.sd_CIE_illuminant_D_series(xy, M1_M2_rounding=False, shape=colour.SpectralShape(380, 780, 1))\n"_s
        u"values = [sd[w] for w in range(380, 781)]\n"_s
        u"print(' '.join(f'{v:.12f}' for v in values))\n"_s;

    QProcess process;
    process.start(u"python3"_s, {u"-c"_s, script, QString::number(cct, 'g', 17)});
    QVERIFY2(process.waitForFinished(), qPrintable(u"python CIE D-series reference failed"_s));
    QVERIFY2(process.exitStatus() == QProcess::NormalExit && process.exitCode() == 0, qPrintable(u"python CIE D-series reference failed"_s));

    const auto parts = QString::fromUtf8(process.readAllStandardOutput()).trimmed().split(QRegularExpression(u"\\s+"_s), Qt::SkipEmptyParts);
    QCOMPARE(parts.size(), g_limitedVisSize);

    QVector<double> expected;
    expected.reserve(g_limitedVisSize);
    bool ok = false;
    for (const auto &part : parts)
    {
        expected.push_back(part.toDouble(&ok));
        QVERIFY(ok);
    }

    const auto sd = CieDIlluminantData::getSpd(cct);
    QCOMPARE(sd.size(), g_limitedVisSize);
    for (size_t i = 0; i < sd.size(); ++i)
        COMPARE_NEAR(sd[i], expected[i], 1e-6);
}

void AlgorithmTests::cri_data()
{
    QTest::addColumn<QString>("sample");

    QTest::newRow("LED1") << u"LED1"_s;
    QTest::newRow("LED9") << u"LED9"_s;
    QTest::newRow("Sun") << u"Sun"_s;
}

void AlgorithmTests::criGenerated_data()
{
    QTest::addColumn<GeneratedSpectrumKind>("kind");
    QTest::addColumn<double>("cct");

    QTest::newRow("blackBody 2700K") << GeneratedSpectrumKind::BlackBody << 2700.0;
    QTest::newRow("blackBody 4500K") << GeneratedSpectrumKind::BlackBody << 4500.0;
    QTest::newRow("blackBody 6500K") << GeneratedSpectrumKind::BlackBody << 6500.0;
    QTest::newRow("daylight 2700K") << GeneratedSpectrumKind::Daylight << 2700.0;
    QTest::newRow("daylight 4500K") << GeneratedSpectrumKind::Daylight << 4500.0;
    QTest::newRow("daylight 6500K") << GeneratedSpectrumKind::Daylight << 6500.0;
}

void AlgorithmTests::criGenerated()
{
    QFETCH(GeneratedSpectrumKind, kind);
    QFETCH(double, cct);

    const auto spectrumKind = static_cast<GeneratedSpectrumKind>(kind);
    const VisData spd = generatedSpectrum(spectrumKind, cct);

    double expectedRa = 0.0;
    vector<double> expectedRi;
    QVERIFY2(referenceCri(spd, expectedRa, expectedRi), qPrintable(u"python CRI reference failed"_s));

    SpdData spdData;
    seedCctDuv(spdData, spd);
    Cri::compute(spdData, spd);

    COMPARE_NEAR(spdData.Ra, expectedRa, 0.5);
    QCOMPARE(spdData.R.size(), 15);
    for (size_t i = 0; i < expectedRi.size(); ++i)
        COMPARE_NEAR(spdData.R[i], expectedRi[i], 0.1);
}

void AlgorithmTests::cri()
{
    QFETCH(QString, sample);
    const VisData *spd = sampleForName(sample, m_led1, m_led9, m_sun);
    QVERIFY2(spd != nullptr, qPrintable(u"unknown sample"_s));

    double expectedRa = 0.0;
    vector<double> expectedRi;
    QVERIFY2(referenceCri(*spd, expectedRa, expectedRi), qPrintable(u"python CRI reference failed"_s));

    SpdData spdData;
    seedCctDuv(spdData, *spd);
    Cri::compute(spdData, *spd);

    COMPARE_NEAR(spdData.Ra, expectedRa, 0.5);
    QCOMPARE(spdData.R.size(), 15);
    for (size_t i = 0; i < expectedRi.size(); ++i)
        COMPARE_NEAR(spdData.R[i], expectedRi[i], 0.1);
}

static Data nativeSpectrum(const VisData &spd, int firstNm = 380, int lastNm = 780)
{
    Data data;
    for (int nm = firstNm; nm <= lastNm; ++nm)
        data.push_back({double(nm), size_t(nm - 380) < spd.size() ? spd[nm - 380] : spd.empty() ? 0.0 : spd.back()});
    return data;
}

static void compareTm30(const VisData &spd)
{
    const auto expected = referenceTm30(spd);
    QVERIFY2(expected, qPrintable(u"python TM-30 reference failed"_s));

    SpdData spdData;
    seedCctDuv(spdData, spd);
    COMPARE_NEAR(spdData.cct, expected->cct, 5.0);
    COMPARE_NEAR(spdData.duv, expected->duv, 5e-5);

    Tm30::compute(spdData, spd);
    COMPARE_NEAR(spdData.tm30Rf, expected->rf, 0.05);
    COMPARE_NEAR(spdData.tm30Rg, expected->rg, 0.05);
    QCOMPARE(spdData.tm30Rfi.size(), Tm30::BIN_COUNT);

    const auto details = Tm30::analyze(spd, spdData.cct);
    QVERIFY(details);
    COMPARE_NEAR(details->rf, expected->rf, 0.05);
    COMPARE_NEAR(details->rg, expected->rg, 0.05);
    array<bool, Tm30::BIN_COUNT> ambiguous{};
    for (int s = 0; s < Tm30::SAMPLE_COUNT; ++s)
    {
        COMPARE_NEAR(details->rfCes[s], expected->rfCes[s], 0.05);
        const int bin = int(floor(details->referenceHue[s] / 22.5)) % Tm30::BIN_COUNT;
        const int expectedBin = int(floor(expected->referenceHue[s] / 22.5)) % Tm30::BIN_COUNT;
        if (bin == expectedBin)
            continue;
        const double hue = expected->referenceHue[s];
        QVERIFY2(abs(hue - 22.5 * round(hue / 22.5)) < 0.5, qPrintable(u"CES %1 is in bin %2 instead of %3"_s.arg(s + 1).arg(bin + 1).arg(expectedBin + 1)));
        ambiguous[bin] = ambiguous[expectedBin] = true;
    }

    for (int i = 0; i < Tm30::BIN_COUNT; ++i)
    {
        if (ambiguous[i])
            continue;
        COMPARE_NEAR(details->rfHj[i], expected->rfHj[i], 0.05);
        COMPARE_NEAR(details->rcsHj[i], expected->rcsHj[i], 0.1);
        COMPARE_NEAR(details->rhsHj[i], expected->rhsHj[i], 1e-3);
        COMPARE_NEAR(details->cvgReference[i].first, expected->cvgReference[i].first, 1e-3);
        COMPARE_NEAR(details->cvgReference[i].second, expected->cvgReference[i].second, 1e-3);
        COMPARE_NEAR(details->cvgTest[i].first, expected->cvgTest[i].first, 1e-3);
        COMPARE_NEAR(details->cvgTest[i].second, expected->cvgTest[i].second, 1e-3);
    }
}

void AlgorithmTests::tm30_data()
{
    QTest::addColumn<QString>("sample");

    QTest::newRow("LED1") << u"LED1"_s;
    QTest::newRow("LED9") << u"LED9"_s;
    QTest::newRow("Sun") << u"Sun"_s;
}

void AlgorithmTests::tm30()
{
    QFETCH(QString, sample);
    const VisData *spd = sampleForName(sample, m_led1, m_led9, m_sun);
    QVERIFY2(spd != nullptr, qPrintable(u"unknown sample"_s));
    compareTm30(*spd);
}

void AlgorithmTests::tm30Generated_data()
{
    QTest::addColumn<GeneratedSpectrumKind>("kind");
    QTest::addColumn<double>("cct");

    for (const double cct : {2700.0, 3000.0, 4200.0, 4500.0, 4800.0, 6500.0})
    {
        QTest::addRow("blackBody %dK", int(cct)) << GeneratedSpectrumKind::BlackBody << cct;
        QTest::addRow("daylight %dK", int(cct)) << GeneratedSpectrumKind::Daylight << cct;
    }
}

void AlgorithmTests::tm30Generated()
{
    QFETCH(GeneratedSpectrumKind, kind);
    QFETCH(double, cct);
    compareTm30(generatedSpectrum(kind, cct));
}

void AlgorithmTests::tm30Identity()
{
    const VisData spd = BlackBody::getViewLimited(3000.0) | ranges::to<VisData>();
    const auto details = Tm30::analyze(spd, 3000.0);
    QVERIFY(details);
    COMPARE_NEAR(details->rf, 100.0, 1e-3);
    COMPARE_NEAR(details->rg, 100.0, 1e-9);
    for (int i = 0; i < Tm30::BIN_COUNT; ++i)
    {
        COMPARE_NEAR(details->rcsHj[i], 0.0, 1e-9);
        COMPARE_NEAR(details->rhsHj[i], 0.0, 1e-9);
        COMPARE_NEAR(details->cvgTest[i].first, details->cvgReference[i].first, 1e-9);
        COMPARE_NEAR(details->cvgTest[i].second, details->cvgReference[i].second, 1e-9);
    }
}

void AlgorithmTests::tm30Report()
{
    SpdData measurement;
    measurement.nativeSpd = nativeSpectrum(m_led1, 340, 1000);
    measurement.setExposure({}, {}, u"NORMAL"_s);
    const auto report = Tm30::report(measurement);
    QCOMPARE(report.status, Tm30::Status::Ok);
    QVERIFY(Tm30::reason(report.status, measurement) == nullptr);

    const auto [cct, duv] = Ohno2013::computeCCT(m_led1);
    COMPARE_NEAR(report.cct, cct, 1e-9);
    COMPARE_NEAR(report.duv, duv, 1e-9);
    const auto details = Tm30::analyze(m_led1, cct);
    QVERIFY(details);
    COMPARE_NEAR(report.details.rf, details->rf, 1e-9);
    COMPARE_NEAR(report.details.rg, details->rg, 1e-9);

    SpdData cri;
    Cri::compute(cri, m_led1);
    COMPARE_NEAR(report.ra, cri.Ra, 1e-9);
    COMPARE_NEAR(report.r9, cri.R[8], 1e-9);
    for (int i = 0; i < Tm30::CRI_SAMPLE_COUNT; ++i)
        COMPARE_NEAR(report.criR[i], cri.R[i], 1e-9);

    const XYZ xyz = CieXyz1931TwoDegData::getXyzFromSpdLimited(m_led1);
    COMPARE_NEAR(report.x, xyz.X / (xyz.X + xyz.Y + xyz.Z), 1e-12);
    COMPARE_NEAR(report.u, 4.0 * xyz.X / (xyz.X + 15.0 * xyz.Y + 3.0 * xyz.Z), 1e-12);
    COMPARE_NEAR(report.v, 9.0 * xyz.Y / (xyz.X + 15.0 * xyz.Y + 3.0 * xyz.Z), 1e-12);
    QCOMPARE(ptrdiff_t(report.details.test.size()), g_limitedVisSize);
    QCOMPARE(ptrdiff_t(report.details.reference.size()), g_limitedVisSize);

    SpdData file;
    file.nativeSpd = nativeSpectrum(m_led1);
    QCOMPARE(Tm30::report(file).status, Tm30::Status::Ok);

    for (const double kelvin : {1700.0, 24000.0})
    {
        SpdData blackBody;
        blackBody.nativeSpd = nativeSpectrum(BlackBody::getViewLimited(kelvin) | ranges::to<VisData>());
        QCOMPARE(Tm30::report(blackBody).status, Tm30::Status::Ok);
    }
}

void AlgorithmTests::tm30ReportStatus_data()
{
    QTest::addColumn<Data>("spectrum");
    QTest::addColumn<QString>("exposure");
    QTest::addColumn<QByteArray>("frame");
    QTest::addColumn<Tm30::Status>("status");

    const VisData nan(g_limitedVisSize, numeric_limits<double>::quiet_NaN());
    const VisData cold = BlackBody::getViewLimited(800.0) | ranges::to<VisData>();
    const VisData hot = BlackBody::getViewLimited(40000.0) | ranges::to<VisData>();
    const VisData warm = BlackBody::getViewLimited(1500.0) | ranges::to<VisData>();
    VisData faint = m_led1;
    for (double &value : faint)
        value *= 1e-30;

    QTest::newRow("empty") << Data() << u"NORMAL"_s << QByteArray() << Tm30::Status::NoCoverage;
    QTest::newRow("starts at 400 nm") << nativeSpectrum(m_led1, 400, 780) << u"NORMAL"_s << QByteArray() << Tm30::Status::NoCoverage;
    QTest::newRow("ends at 770 nm") << nativeSpectrum(m_led1, 380, 770) << u"NORMAL"_s << QByteArray() << Tm30::Status::NoCoverage;
    QTest::newRow("zero") << nativeSpectrum(m_zero) << u"NORMAL"_s << QByteArray() << Tm30::Status::NoSignal;
    QTest::newRow("too faint for a chromaticity") << nativeSpectrum(faint) << u"NORMAL"_s << QByteArray() << Tm30::Status::NoSignal;
    QTest::newRow("NaN") << nativeSpectrum(nan) << u"NORMAL"_s << QByteArray() << Tm30::Status::NotFinite;
    QTest::newRow("underexposed") << nativeSpectrum(m_led1) << u"UNDER"_s << QByteArray() << Tm30::Status::Underexposed;
    QTest::newRow("saturated") << nativeSpectrum(m_led1) << u"OVER"_s << QByteArray() << Tm30::Status::Saturated;
    QTest::newRow("800 K") << nativeSpectrum(cold) << u"NORMAL"_s << QByteArray() << Tm30::Status::CctOutOfRange;
    QTest::newRow("40000 K") << nativeSpectrum(hot) << u"NORMAL"_s << QByteArray() << Tm30::Status::CctOutOfRange;
    QTest::newRow("1500 K") << nativeSpectrum(warm) << u"NORMAL"_s << QByteArray() << Tm30::Status::CctOutOfRange;
    QTest::newRow("unknown exposure") << nativeSpectrum(m_led1) << u"unknown"_s << QByteArray() << Tm30::Status::ExposureUnknown;
    QTest::newRow("device frame without a status") << nativeSpectrum(m_led1) << QString() << QByteArray("frame") << Tm30::Status::ExposureUnknown;
}

void AlgorithmTests::tm30ReportStatus()
{
    QFETCH(Data, spectrum);
    QFETCH(QString, exposure);
    QFETCH(QByteArray, frame);
    QFETCH(Tm30::Status, status);

    SpdData measurement;
    measurement.nativeSpd = spectrum;
    measurement.setExposure(frame, {}, exposure);
    const auto report = Tm30::report(measurement);
    QCOMPARE(report.status, status);
    QVERIFY(Tm30::reason(report.status, measurement) != nullptr);
    QCOMPARE(report.details.rf, 0.0);
}

void AlgorithmTests::criSampleColors()
{
    const auto &colors = Tm30::criSampleColors();
    auto dominant = [&colors](int sample) {
        const auto &rgb = colors[sample - 1];
        return int(ranges::max_element(rgb) - rgb.begin());
    };
    QCOMPARE(dominant(9), 0);
    QCOMPARE(dominant(11), 1);
    QCOMPARE(dominant(12), 2);
    QVERIFY(colors[0] != colors[1]);
}

// Fills the fields that SpectrometerWorker::processSpd computes and Metrics::report reads.
static SpdData metricsMeasurement(const VisData &spd)
{
    SpdData measurement;
    measurement.nativeSpd = nativeSpectrum(spd);
    measurement.spd = measurement.nativeSpd;
    measurement.minNm = 380.0;
    measurement.maxNm = 780.0;
    const XYZ xyz = CieXyz1931TwoDegData::getXyzFromSpdLimited(spd);
    measurement.X = xyz.X;
    measurement.Y = xyz.Y;
    measurement.Z = xyz.Z;
    measurement.sumXYZ = xyz.X + xyz.Y + xyz.Z;
    measurement.x = xyz.X / measurement.sumXYZ;
    measurement.y = xyz.Y / measurement.sumXYZ;
    measurement.lux = 683.002 * xyz.Y;
    tie(measurement.cct, measurement.duv) = Ohno2013::computeCCT(spd);
    measurement.peakWavelength = ranges::max_element(measurement.spd, {}, &Entry::second)->first;
    measurement.dominantWavelength = Helpers::dominantWavelength(xyz);
    measurement.spRatio = 1.5;
    measurement.melanopicLux = 400.0;
    measurement.mder = 400.0 / measurement.lux;
    measurement.eb = 0.25;
    measurement.par = 2.0;
    measurement.ppfd = 9.0;
    return measurement;
}

static Metrics::Report reportOf(const SpdData &measurement)
{
    return Metrics::report(measurement, measurement);
}

void AlgorithmTests::metricsReport()
{
    auto measurement = metricsMeasurement(m_led1);
    measurement.setExposure("frame", {}, u"NORMAL"_s);
    auto report = Metrics::report(measurement, measurement);
    QCOMPARE(report.status, Metrics::Status::Ok);
    QVERIFY(Metrics::reason(report.status, measurement) == nullptr);
    QCOMPARE(report.illuminance, measurement.lux);
    QCOMPARE(report.cct, measurement.cct);
    QCOMPARE(report.duv, measurement.duv);
    QCOMPARE(report.dominantWavelength, measurement.dominantWavelength);
    QVERIFY(report.dominantWavelength > 0.0);
    QCOMPARE(report.melanopicEdi, 400.0);
    QCOMPARE(report.blueLightEfficacy, 0.25 / measurement.lux);
    const double denominator = measurement.X + 15.0 * measurement.Y + 3.0 * measurement.Z;
    COMPARE_NEAR(report.u, 4.0 * measurement.X / denominator, 1e-12);
    COMPARE_NEAR(report.v, 9.0 * measurement.Y / denominator, 1e-12);

    const VisData flat(g_limitedVisSize, 0.5);
    report = reportOf(metricsMeasurement(flat));
    QCOMPARE(report.status, Metrics::Status::Ok);
    COMPARE_NEAR(report.irradiance, 200.0, 1e-9);

    VisData purple(g_limitedVisSize, 0.0);
    purple[420 - 380] = 1.0;
    purple[680 - 380] = 3.0;
    report = reportOf(metricsMeasurement(purple));
    QCOMPARE(report.status, Metrics::Status::Ok);
    QCOMPARE(report.dominantWavelength, 0.0);

    VisData tinted = BlackBody::getViewLimited(3000.0) | ranges::to<VisData>();
    tinted[530 - 380] += 40.0 * ranges::max(tinted);
    const auto far = metricsMeasurement(tinted);
    report = Metrics::report(far, far);
    QVERIFY2(far.duv > 0.05 && far.cct > 1000.0 && far.cct < 25000.0, qPrintable(u"%1 K, Duv %2"_s.arg(far.cct).arg(far.duv)));
    QCOMPARE(report.cct, far.cct);
    QCOMPARE(report.duv, far.duv);

    VisData green(g_limitedVisSize, 0.0);
    green[530 - 380] = 1.0;
    report = reportOf(metricsMeasurement(green));
    COMPARE_NEAR(report.dominantWavelength, 530.0, 1.0);

    const VisData warm = BlackBody::getViewLimited(800.0) | ranges::to<VisData>();
    report = reportOf(metricsMeasurement(warm));
    QCOMPARE(report.status, Metrics::Status::Ok);
    QCOMPARE(report.cct, 0.0);
}

void AlgorithmTests::exposureReasons()
{
    SpdData measurement;
    measurement.exposure.mode = ExposureMode::Automatic;
    for (const auto status : {Metrics::Status::Underexposed, Metrics::Status::Saturated})
        QVERIFY(QString::fromUtf8(Metrics::reason(status, measurement)).contains(u"while automatic exposure adjusts"_s));
    QVERIFY(QString::fromUtf8(Tm30::reason(Tm30::Status::Saturated, measurement)).contains(u"while automatic exposure adjusts"_s));
    measurement.exposure.mode = ExposureMode::Manual;
    for (const auto status : {Metrics::Status::Underexposed, Metrics::Status::Saturated})
        QVERIFY(QString::fromUtf8(Metrics::reason(status, measurement)).contains(u"manual exposure"_s));
}

void AlgorithmTests::metricsStatus_data()
{
    QTest::addColumn<QString>("exposure");
    QTest::addColumn<QByteArray>("frame");
    QTest::addColumn<double>("scale");
    QTest::addColumn<Metrics::Status>("status");

    const double nan = numeric_limits<double>::quiet_NaN();
    QTest::newRow("file") << QString() << QByteArray() << 1.0 << Metrics::Status::Ok;
    QTest::newRow("zero") << u"NORMAL"_s << QByteArray("frame") << 0.0 << Metrics::Status::NoSignal;
    QTest::newRow("negative") << u"NORMAL"_s << QByteArray("frame") << -1.0 << Metrics::Status::NoSignal;
    QTest::newRow("too faint for a chromaticity") << u"NORMAL"_s << QByteArray("frame") << 1e-30 << Metrics::Status::NoSignal;
    QTest::newRow("NaN") << u"NORMAL"_s << QByteArray("frame") << nan << Metrics::Status::NotFinite;
    QTest::newRow("underexposed") << u"UNDER"_s << QByteArray("frame") << 1.0 << Metrics::Status::Underexposed;
    QTest::newRow("saturated") << u"OVER"_s << QByteArray("frame") << 1.0 << Metrics::Status::Saturated;
    QTest::newRow("unknown exposure") << u"unknown"_s << QByteArray("frame") << 1.0 << Metrics::Status::ExposureUnknown;
    QTest::newRow("device frame without a status") << QString() << QByteArray("frame") << 1.0 << Metrics::Status::ExposureUnknown;
}

void AlgorithmTests::metricsStatus()
{
    QFETCH(QString, exposure);
    QFETCH(QByteArray, frame);
    QFETCH(double, scale);
    QFETCH(Metrics::Status, status);

    VisData spd = m_led1;
    for (double &value : spd)
        value *= scale;
    auto measurement = metricsMeasurement(spd);
    measurement.setExposure(frame, {}, exposure);
    const auto report = Metrics::report(measurement, measurement);
    QCOMPARE(report.status, status);
    QCOMPARE(Metrics::reason(report.status, measurement) == nullptr, status == Metrics::Status::Ok);
    if (status != Metrics::Status::Ok)
        QCOMPARE(report.illuminance, 0.0);
}

QTEST_APPLESS_MAIN(AlgorithmTests)
