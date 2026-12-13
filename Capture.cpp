#include "Capture.hpp"
#include "Metrics.hpp"
#include "Tm30.hpp"
#include <QTemporaryDir>
#include <QJsonDocument>
#include <QJsonArray>
#include <QJsonObject>
#include <QUuid>

namespace {

void writeFile(const QDir &dir, const QString &name, const QByteArray &bytes)
{
    QSaveFile file(dir.filePath(name));
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit())
        throw runtime_error(QString(name + u": "_s + file.errorString()).toStdString());
}

QString point(double x, double y)
{
    return QString::number(x, 'f', 3) + u","_s + QString::number(y, 'f', 3) + u" "_s;
}

const char *statusName(Tm30::Status status)
{
    switch (status)
    {
        case Tm30::Status::Ok: return "ok";
        case Tm30::Status::NoCoverage: return "no_coverage";
        case Tm30::Status::NoSignal: return "no_signal";
        case Tm30::Status::Underexposed: return "underexposed";
        case Tm30::Status::Saturated: return "saturated";
        case Tm30::Status::ExposureUnknown: return "exposure_unknown";
        case Tm30::Status::CctOutOfRange: return "cct_out_of_range";
        case Tm30::Status::NotFinite: return "not_finite";
    }
    return "unknown";
}

const char *statusName(Metrics::Status status)
{
    switch (status)
    {
        case Metrics::Status::Ok: return "ok";
        case Metrics::Status::NoSignal: return "no_signal";
        case Metrics::Status::Underexposed: return "underexposed";
        case Metrics::Status::Saturated: return "saturated";
        case Metrics::Status::ExposureUnknown: return "exposure_unknown";
        case Metrics::Status::NotFinite: return "not_finite";
    }
    return "unknown";
}

QString num(double value, int decimals)
{
    QString text = QString::number(value, 'f', decimals);
    if (text.startsWith(u'-') && ranges::all_of(text.sliced(1), [](QChar c) { return c == u'0' || c == u'.'; }))
        text.remove(0, 1);
    return text;
}

QString significant(double value)
{
    return abs(value) >= 1000.0 ? num(value, 0) : QString::number(value, 'g', 4);
}

QString hex(const Tm30::Rgb &color)
{
    return QString::asprintf("#%02x%02x%02x", color[0], color[1], color[2]);
}

QString figure(const QString &caption, const QString &label, const QString &svg)
{
    return u"<figure role='img' aria-label='%1'>%2<figcaption>%3</figcaption></figure>"_s.arg(label, svg, caption);
}

QString svgCvg(const Tm30::Report &report)
{
    constexpr double scale = 200.0 / 1.5;
    const auto sx = [](double x) { return 200.0 + scale * x; };
    const auto sy = [](double y) { return 200.0 - scale * y; };
    const auto &d = report.details;
    QString svg = u"<svg viewBox='0 0 400 400' width='400'><rect x='0' y='0' width='400' height='400' class='frame'/>"_s;
    for (int j = 0; j < Tm30::BIN_COUNT; ++j)
    {
        const double a0 = numbers::pi / 180.0 * 22.5 * j;
        const double a1 = numbers::pi / 180.0 * 22.5 * (j + 1);
        svg += u"<path d='M200,200 L%1,%2 A200,200 0 0 0 %3,%4 Z' fill='%5' fill-opacity='0.18'/>"_s
            .arg(num(sx(1.5 * cos(a0)), 2), num(sy(1.5 * sin(a0)), 2), num(sx(1.5 * cos(a1)), 2), num(sy(1.5 * sin(a1)), 2), hex(Tm30::binColor(j)));
    }
    for (int j = 0; j < Tm30::BIN_COUNT; ++j)
    {
        const double a = numbers::pi / 180.0 * 22.5 * j;
        svg += u"<line x1='200' y1='200' x2='%1' y2='%2' class='thin'/>"_s.arg(num(sx(1.5 * cos(a)), 2), num(sy(1.5 * sin(a)), 2));
    }
    for (const double radius : {0.8, 0.9, 1.1, 1.2})
        svg += u"<circle cx='200' cy='200' r='%1' class='thin' stroke-dasharray='4 3' fill='none'/>"_s.arg(num(scale * radius, 2));
    svg += u"<circle cx='200' cy='200' r='%1' class='ring' fill='none'/>"_s.arg(num(scale, 2));
    for (int j = 0; j < Tm30::BIN_COUNT; ++j)
    {
        const double a = numbers::pi / 180.0 * (22.5 * j + 11.25);
        svg += u"<text x='%1' y='%2' text-anchor='middle' dominant-baseline='central' font-size='13'>%3</text>"_s
            .arg(num(sx(1.38 * cos(a)), 2), num(sy(1.38 * sin(a)), 2)).arg(j + 1);
    }
    QString polygon;
    for (int j = 0; j < Tm30::BIN_COUNT; ++j)
    {
        const auto [rx, ry] = d.cvgReference[j];
        const auto [tx, ty] = d.cvgTest[j];
        const double x0 = sx(rx), y0 = sy(ry), x1 = sx(tx), y1 = sy(ty);
        const QString color = hex(Tm30::binColor(j));
        svg += u"<line x1='%1' y1='%2' x2='%3' y2='%4' stroke='%5' stroke-width='2.5'/>"_s
            .arg(num(x0, 2), num(y0, 2), num(x1, 2), num(y1, 2), color);
        const double length = hypot(x1 - x0, y1 - y0);
        if (length > 3)
        {
            const double ux = (x1 - x0) / length, uy = (y1 - y0) / length;
            svg += u"<polygon points='%1%2%3' fill='%4'/>"_s
                .arg(point(x1 + ux * 3, y1 + uy * 3), point(x1 - ux * 7 - uy * 4, y1 - uy * 7 + ux * 4), point(x1 - ux * 7 + uy * 4, y1 - uy * 7 - ux * 4), color);
        }
        polygon += point(x1, y1);
    }
    svg += u"<polygon points='%1' fill='none' stroke='#f05046' stroke-width='2' stroke-linejoin='round'/>"_s.arg(polygon);
    svg += u"<text x='8' y='20' font-size='15'>Rf %1</text><text x='392' y='20' font-size='15' text-anchor='end'>Rg %2</text>"
            "<text x='8' y='388' font-size='15'>CCT %3 K</text><text x='392' y='388' font-size='15' text-anchor='end'>Duv %4</text></svg>"_s
        .arg(num(report.details.rf, 0), num(report.details.rg, 0), num(report.cct, 0), num(report.duv, 4));
    return svg;
}

QString svgSpd(const Tm30::Report &report)
{
    constexpr double left = 56, right = 590, top = 12, bottom = 180;
    const auto &d = report.details;
    const double peak = max(*ranges::max_element(d.test), *ranges::max_element(d.reference));
    const double topValue = peak > 0 ? peak : 1;
    const auto sx = [&](double nm) { return left + (right - left) * (nm - 380) / 400.0; };
    const auto sy = [&](double v) { return bottom - (bottom - top) * v / topValue; };
    QString svg = u"<svg viewBox='0 0 600 220' width='600'><path d='M%1,%2V%3H%4' class='axis' fill='none'/>"_s
        .arg(num(left, 0), num(top, 0), num(bottom, 0), num(right, 0));
    for (const int nm : {400, 500, 600, 700})
        svg += u"<line x1='%1' y1='%2' x2='%1' y2='%3' class='thin'/><text x='%1' y='%4' font-size='12' text-anchor='middle'>%5</text>"_s
            .arg(num(sx(nm), 1), num(top, 0), num(bottom, 0), num(bottom + 14, 0)).arg(nm);
    svg += u"<text x='%1' y='%2' font-size='12' text-anchor='end'>0</text><text x='%1' y='%3' font-size='12' text-anchor='end'>%4</text>"_s
        .arg(num(left - 4, 0), num(bottom, 0), num(top + 8, 0), num(topValue, 2));
    svg += u"<text x='%1' y='212' font-size='12' text-anchor='middle'>Wavelength (nm)</text>"
            "<text transform='translate(12 %2) rotate(-90)' font-size='12' text-anchor='middle'>Relative power (equal luminance)</text>"_s
        .arg(num((left + right) / 2, 0), num((top + bottom) / 2, 0));
    QString reference, test;
    for (int i = 0; i < d.test.size(); ++i)
    {
        reference += point(sx(380 + i), sy(d.reference[i]));
        test += point(sx(380 + i), sy(d.test[i]));
    }
    svg += u"<polyline points='%1' fill='none' stroke='#8a8a8a' stroke-width='1.5' stroke-dasharray='5 3'/>"
            "<polyline points='%2' fill='none' stroke='#f05046' stroke-width='1.5'/>"
            "<text x='%3' y='26' font-size='12' fill='#f05046'>Test</text><text x='%3' y='42' font-size='12' fill='#8a8a8a'>Reference</text></svg>"_s
        .arg(reference, test, num(right - 70, 0));
    return svg;
}

QString svgBars(const double *values, int count, double low, double high, const function<QString(int)> &color,
                bool numbered, const QString &xLabel, int decimals)
{
    constexpr double left = 56, right = 590, top = 12, bottom = 170;
    const auto sy = [&](double v) { return bottom - (bottom - top) * (clamp(v, low, high) - low) / (high - low); };
    const double zero = sy(0);
    const double slot = (right - left) / count;
    QString svg = u"<svg viewBox='0 0 600 220' width='600'>"_s;
    for (int i = 0; i < count; ++i)
    {
        const double y = sy(values[i]);
        svg += u"<rect x='%1' y='%2' width='%3' height='%4' fill='%5'/>"_s
            .arg(num(left + slot * i + slot * 0.1, 2), num(min(y, zero), 2), num(slot * 0.8, 2), num(max(abs(y - zero), 0.5), 2), color(i));
        if (numbered)
            svg += u"<text x='%1' y='%2' font-size='11' text-anchor='middle'>%3</text>"_s
                .arg(num(left + slot * (i + 0.5), 2), num(bottom + 14, 0)).arg(i + 1);
    }
    svg += u"<path d='M%1,%2V%3H%4' class='axis' fill='none'/><line x1='%1' y1='%5' x2='%4' y2='%5' class='axis'/>"_s
        .arg(num(left, 0), num(top, 0), num(bottom, 0), num(right, 0), num(zero, 2));
    for (const double tick : {low, high})
        svg += u"<text x='%1' y='%2' font-size='12' text-anchor='end'>%3</text>"_s
            .arg(num(left - 4, 0), num(sy(tick) + 4, 0), num(tick, decimals));
    if (low < 0 && high > 0)
        svg += u"<text x='%1' y='%2' font-size='12' text-anchor='end'>0</text>"_s.arg(num(left - 4, 0), num(zero + 4, 0));
    svg += u"<text x='%1' y='212' font-size='12' text-anchor='middle'>%2</text></svg>"_s.arg(num((left + right) / 2, 0), xLabel);
    return svg;
}

double criLow(const Tm30::Report &report)
{
    return min(0.0, floor(ranges::min(report.criR) / 20.0) * 20.0);
}

QString html(const SpdData &measurement, const Tm30::Report &report, const Metrics::Report &metrics, const QString &points, double peak)
{
    const auto &spd = measurement.nativeSpd;
    QString page = u"<!doctype html><html lang='en'><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>"
        "<title>Spectrum, color rendition and light metrics</title><style>"
        ":root{color-scheme:light dark;--fg:#1b1b1b;--bg:#fff;--muted:#555;--grid:#ccc}"
        "@media (prefers-color-scheme:dark){:root{--fg:#ececec;--bg:#161616;--muted:#aaa;--grid:#444}}"
        "body{font:16px system-ui;max-width:64rem;margin:2rem auto;padding:0 1rem;color:var(--fg);background:var(--bg)}"
        "svg{max-width:100%;height:auto;color:var(--fg)}svg text{fill:currentColor}"
        ".frame{fill:none;stroke:var(--grid)}.thin{stroke:var(--grid);stroke-width:1;fill:none}.ring,.axis{stroke:currentColor;stroke-width:1.5}"
        "dl{display:grid;grid-template-columns:repeat(auto-fill,minmax(9rem,1fr));gap:.5rem 1rem}dl div{margin:0}dt{color:var(--muted);font-size:.85rem}dd{margin:0;font-size:1.2rem;font-variant-numeric:tabular-nums}"
        ".figures{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,22rem),1fr));gap:1rem}figure{margin:0}figcaption{font-size:.9rem;color:var(--muted)}"
        ".unavailable{padding:1rem;border:2px solid #c0392b;border-radius:.5rem}"
        "th,td{padding:.15em 1em;text-align:right}footer{color:var(--muted);font-size:.9rem}"
        "@media print{:root{--fg:#000;--bg:#fff;--muted:#333;--grid:#bbb}figure,details{break-inside:avoid}body{margin:0;max-width:none}}"
        "</style></head><body><h1>Spectrum measurement</h1>"_s;
    page += u"<p>%1<br>%2</p>"_s.arg(measurement.deviceId.toHtmlEscaped(), measurement.date.toUTC().toString(Qt::ISODateWithMs));
    if (measurement.exposureMs > 0)
        page += u"<p>Exposure %1 ms &nbsp; %2 &nbsp; %3</p>"_s.arg(measurement.exposureMs).arg(measurement.exposureMode.toHtmlEscaped(), measurement.exposureStatus.toHtmlEscaped());

    const auto item = [](const QString &name, const QString &value) { return u"<div><dt>%1</dt><dd>%2</dd></div>"_s.arg(name, value); };
    const auto &d = report.details;
    page += u"<h2>Color rendition</h2>"_s;
    if (report.status != Tm30::Status::Ok)
        page += u"<p class='unavailable'>%1</p>"_s.arg(QString::fromUtf8(Tm30::reason(report.status)).toHtmlEscaped());
    else
    {
        page += u"<dl>"_s
            + item(u"Rf"_s, num(d.rf, 1)) + item(u"Rg"_s, num(d.rg, 1))
            + item(u"CCT (K)"_s, num(report.cct, 0)) + item(u"Duv"_s, num(report.duv, 4))
            + item(u"Rf,h1"_s, num(d.rfHj[0], 1)) + item(u"Rcs,h1 (%)"_s, num(d.rcsHj[0], 1))
            + item(u"Ra"_s, num(report.ra, 1)) + item(u"R9"_s, num(report.r9, 1))
            + item(u"x"_s, num(report.x, 4)) + item(u"y"_s, num(report.y, 4))
            + item(u"u&prime;"_s, num(report.u, 4)) + item(u"v&prime;"_s, num(report.v, 4)) + u"</dl><div class='figures'>"_s;
        const auto bin = [](int j) { return hex(Tm30::binColor(j)); };
        page += figure(u"Color vector graphic (hue bins 1-16; arrows run from reference to test)"_s, u"Color vector graphic"_s, svgCvg(report));
        page += figure(u"Test and reference spectra at equal luminance, 380-780 nm"_s, u"Test and reference spectral power distributions"_s, svgSpd(report));
        page += figure(u"Local color fidelity Rf,hj by hue bin (0-100)"_s, u"Local color fidelity by hue bin"_s,
            svgBars(d.rfHj.data(), Tm30::BIN_COUNT, 0, 100, bin, true, u"Hue bin"_s, 0));
        page += figure(u"Local chroma shift Rcs,hj by hue bin (%)"_s, u"Local chroma shift by hue bin"_s,
            svgBars(d.rcsHj.data(), Tm30::BIN_COUNT, -40, 40, bin, true, u"Hue bin"_s, 0));
        page += figure(u"Local hue shift Rhs,hj by hue bin"_s, u"Local hue shift by hue bin"_s,
            svgBars(d.rhsHj.data(), Tm30::BIN_COUNT, -0.5, 0.5, bin, true, u"Hue bin"_s, 1));
        page += figure(u"Color sample fidelity Rf,CES for the 99 color evaluation samples"_s, u"Color sample fidelity for the 99 color evaluation samples"_s,
            svgBars(d.rfCes.data(), Tm30::SAMPLE_COUNT, 0, 100, [](int i) { return hex(Tm30::sampleColors()[i]); }, false, u"CES 1-99"_s, 0));
        page += figure(u"CIE 13.3 special color rendering indices R1-R14"_s, u"CIE special color rendering indices R1 to R14"_s,
            svgBars(report.criR.data(), Tm30::CRI_SAMPLE_COUNT, criLow(report), 100, [](int i) { return hex(Tm30::criSampleColors()[i]); }, true,
                u"Test color sample"_s, 0));
        page += u"</div>"_s;
    }

    page += u"<h2>Light metrics</h2>"_s;
    if (metrics.status != Metrics::Status::Ok)
        page += u"<p class='unavailable'>%1</p>"_s.arg(QString::fromUtf8(Metrics::reason(metrics.status)).toHtmlEscaped());
    else
    {
        const QString none = u"—"_s;
        page += u"<p>Calculated from the measured spectrum between %1 and %2 nm.</p><dl>"_s.arg(metrics.minNm).arg(metrics.maxNm)
            + item(u"Illuminance (lx)"_s, significant(metrics.illuminance))
            + item(u"Irradiance (W/m²)"_s, significant(metrics.irradiance))
            + item(u"CCT (K)"_s, metrics.cct > 0 ? num(metrics.cct, 0) : none)
            + item(u"Duv"_s, metrics.cct > 0 ? num(metrics.duv, 4) : none)
            + item(u"x"_s, num(metrics.x, 4)) + item(u"y"_s, num(metrics.y, 4))
            + item(u"u&prime;"_s, num(metrics.u, 4)) + item(u"v&prime;"_s, num(metrics.v, 4))
            + item(u"Peak wavelength (nm)"_s, num(metrics.peakWavelength, 0))
            + item(u"Dominant wavelength (nm)"_s, metrics.dominantWavelength > 0 ? num(metrics.dominantWavelength, 0) : none)
            + item(u"S/P ratio"_s, num(metrics.spRatio, 2))
            + item(u"Melanopic EDI (lx)"_s, significant(metrics.melanopicEdi))
            + item(u"Melanopic DER"_s, num(metrics.melanopicDer, 3))
            + item(u"Blue-light hazard E<sub>B</sub> (W/m²)"_s, significant(metrics.blueLightHazard))
            + item(u"Blue-light hazard efficacy (mW/lm)"_s, significant(metrics.blueLightEfficacy * 1000.0))
            + item(u"PAR, 400-700 nm (W/m²)"_s, significant(metrics.par))
            + item(u"PPFD (µmol/(m²·s))"_s, significant(metrics.ppfd))
            + u"</dl>"_s;
    }

    page += u"<h3>Spectral irradiance</h3><svg viewBox='0 0 600 150' width='600' role='img' aria-label='Full measured spectrum'>"
            "<polyline points='%1' fill='none' stroke='#17669d' stroke-width='1.5'/></svg>"
            "<p>%2–%3 nm · %4 samples · peak %5 W m⁻² nm⁻¹</p>"_s
        .arg(points).arg(spd.first().first).arg(spd.last().first).arg(spd.size()).arg(peak);

    if (report.status == Tm30::Status::Ok)
    {
        page += u"<details open><summary>Values by hue bin</summary><table><tr><th>Bin</th><th>Rf,hj</th><th>Rcs,hj (%)</th><th>Rhs,hj</th></tr>"_s;
        for (int j = 0; j < Tm30::BIN_COUNT; ++j)
            page += u"<tr><td>%1</td><td>%2</td><td>%3</td><td>%4</td></tr>"_s
                .arg(j + 1).arg(num(d.rfHj[j], 1), num(d.rcsHj[j], 1), num(d.rhsHj[j], 3));
        page += u"</table></details><details><summary>CIE 13.3 color rendering indices</summary><table><tr><th>Ra</th>"_s;
        for (int i = 0; i < Tm30::CRI_SAMPLE_COUNT; ++i)
            page += u"<th>R%1</th>"_s.arg(i + 1);
        page += u"</tr><tr><td>%1</td>"_s.arg(num(report.ra, 1));
        for (const double value : report.criR)
            page += u"<td>%1</td>"_s.arg(num(value, 1));
        page += u"</tr></table></details>"_s;
    }
    page += u"<footer>Color rendition is calculated with the ANSI/IES TM-30-18 method and CIE 13.3. Colors are for orientation only.</footer></body></html>"_s;
    return page;
}

}

QString Capture::save(const SpdData &measurement, const QString &documents, const Tm30::Report *supplied)
{
    const auto &spd = measurement.nativeSpd;
    if (spd.isEmpty())
        throw runtime_error("Only a live reading from a Y2 spectrometer can be saved as a capture");
    if (documents.isEmpty())
        throw runtime_error("A Documents folder is required to save a capture");
    QDir captures(QDir(documents).filePath(u"Captures"_s));
    if (!captures.mkpath(u"."_s))
        throw runtime_error("Unable to create the Captures folder");
    QTemporaryDir temp(captures.filePath(u".capture-XXXXXX"_s));
    if (!temp.isValid())
        throw runtime_error(temp.errorString().toStdString());
    const QDir staging(temp.path());

    QByteArray csv = "wavelength_nm,spectral_irradiance_W_m-2_nm-1\n";
    QString points;
    const double peak = ranges::max_element(spd, {}, &Entry::second)->second;
    const double range = spd.last().first - spd.first().first;
    for (const auto &[nm, value] : spd)
    {
        csv += QByteArray::number(nm, 'g', 17) + "," + QByteArray::number(value, 'g', 17) + "\n";
        points += point(range > 0 ? 5 + 590 * (nm - spd.first().first) / range : 5, peak > 0 ? 145 - 140 * value / peak : 145);
    }
    writeFile(staging, u"spectrum.csv"_s, csv);
    if (!measurement.deviceFrame.isEmpty())
        writeFile(staging, u"device-frame.bin"_s, measurement.deviceFrame);

    QJsonObject metadata{
        {u"device"_s, measurement.deviceId},
        {u"measured_at_utc"_s, measurement.date.toUTC().toString(Qt::ISODateWithMs)},
        {u"exposure_ms"_s, measurement.exposureMs > 0 ? QJsonValue(round(measurement.exposureMs * 1000) / 1000) : QJsonValue()},
        {u"exposure_mode"_s, measurement.exposureMode},
        {u"exposure_status"_s, measurement.exposureStatus},
        {u"samples"_s, spd.size()},
        {u"first_nm"_s, spd.first().first},
        {u"last_nm"_s, spd.last().first}
    };
    const Tm30::Report computed = supplied ? Tm30::Report() : Tm30::report(measurement);
    const Tm30::Report &report = supplied ? *supplied : computed;
    QJsonObject tm30{{u"status"_s, QString::fromLatin1(statusName(report.status))}};
    if (report.status == Tm30::Status::Ok)
    {
        tm30.insert(u"rf"_s, report.details.rf);
        tm30.insert(u"rg"_s, report.details.rg);
        tm30.insert(u"cct"_s, report.cct);
        tm30.insert(u"duv"_s, report.duv);
        tm30.insert(u"cri_ra"_s, report.ra);
        QJsonArray criR;
        for (const double value : report.criR)
            criR.append(value);
        tm30.insert(u"cri_r"_s, criR);
    }
    metadata.insert(u"tm30"_s, tm30);
    const auto metrics = Metrics::report(measurement);
    QJsonObject light{{u"status"_s, QString::fromLatin1(statusName(metrics.status))}};
    if (metrics.status == Metrics::Status::Ok)
    {
        light.insert(u"first_nm"_s, metrics.minNm);
        light.insert(u"last_nm"_s, metrics.maxNm);
        light.insert(u"illuminance_lx"_s, metrics.illuminance);
        light.insert(u"irradiance_W_m-2"_s, metrics.irradiance);
        light.insert(u"x"_s, metrics.x);
        light.insert(u"y"_s, metrics.y);
        light.insert(u"u_prime"_s, metrics.u);
        light.insert(u"v_prime"_s, metrics.v);
        light.insert(u"cct_K"_s, metrics.cct > 0 ? QJsonValue(metrics.cct) : QJsonValue());
        light.insert(u"duv"_s, metrics.cct > 0 ? QJsonValue(metrics.duv) : QJsonValue());
        light.insert(u"peak_nm"_s, metrics.peakWavelength);
        light.insert(u"dominant_nm"_s, metrics.dominantWavelength > 0 ? QJsonValue(metrics.dominantWavelength) : QJsonValue());
        light.insert(u"sp_ratio"_s, metrics.spRatio);
        light.insert(u"melanopic_edi_lx"_s, metrics.melanopicEdi);
        light.insert(u"melanopic_der"_s, metrics.melanopicDer);
        light.insert(u"blue_light_hazard_W_m-2"_s, metrics.blueLightHazard);
        light.insert(u"blue_light_hazard_efficacy_W_lm-1"_s, metrics.blueLightEfficacy);
        light.insert(u"par_W_m-2"_s, metrics.par);
        light.insert(u"ppfd_umol_m-2_s-1"_s, metrics.ppfd);
    }
    metadata.insert(u"metrics"_s, light);
    writeFile(staging, u"measurement.json"_s, QJsonDocument(metadata).toJson());

    writeFile(staging, u"report.html"_s, html(measurement, report, metrics, points, peak).toUtf8());

    const auto stamp = measurement.date.isValid() ? measurement.date : QDateTime::currentDateTimeUtc();
    const QString name = stamp.toUTC().toString(u"yyyyMMdd-HHmmss-zzz"_s) + u"-"_s + QUuid::createUuid().toString(QUuid::Id128).left(8);
    constexpr auto folderPermissions = QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner | QFile::ReadGroup
        | QFile::ExeGroup | QFile::ReadOther | QFile::ExeOther;
    if (!QFile::setPermissions(staging.path(), folderPermissions))
        throw runtime_error("Unable to set the capture folder's permissions");
    if (!captures.rename(staging.dirName(), name))
        throw runtime_error("Unable to publish the finished capture");
    temp.setAutoRemove(false);
    return name;
}
