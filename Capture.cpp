#include "Capture.hpp"
#include "DataSeqIterp.hpp"
#include "Ohno2013.hpp"
#include "Tm30.hpp"
#include <QTemporaryDir>
#include <QJsonDocument>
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

QString tm30(const Data &spectrum)
{
    if (spectrum.first().first > 380 || spectrum.last().first < 780)
        return u"<p>TM-30 requires coverage from 380 to 780 nm.</p>"_s;
    VisData visible;
    DataSeqIterp sample(spectrum);
    for (int nm = 380; nm <= 780; ++nm)
        visible.append(sample.get(nm));
    if (ranges::none_of(visible, [](double value) { return value > 0; }))
        return u"<p>No visible signal for TM-30.</p>"_s;
    SpdData metrics;
    tie(metrics.cct, metrics.duv) = Ohno2013::computeCCT(visible);
    if (metrics.cct >= 1000)
        Tm30::compute(metrics, visible);
    if (metrics.tm30Rfi.size() != 16 || !isfinite(metrics.tm30Rf) || !isfinite(metrics.tm30Rg))
        return u"<p>Color rendition could not be calculated for this spectrum.</p>"_s;

    QString report = u"<p><b>Fidelity Rf %1 &nbsp; Gamut Rg %2</b><br>CCT %3 K &nbsp; Duv %4</p>"_s
        .arg(metrics.tm30Rf, 0, 'f', 1).arg(metrics.tm30Rg, 0, 'f', 1)
        .arg(metrics.cct, 0, 'f', 0).arg(metrics.duv, 0, 'f', 5);
    QString reference, test, rows;
    for (int i = 0; i < 16; ++i)
    {
        const auto [a, b] = metrics.tm30ReferenceBins[i];
        const auto [ta, tb] = metrics.tm30TestBins[i];
        const auto radius = hypot(a, b);
        if (radius > 0)
        {
            reference += point(150 + 95 * a / radius, 150 - 95 * b / radius);
            test += point(150 + 95 * ta / radius, 150 - 95 * tb / radius);
        }
        rows += u"<tr><td>%1</td><td>%2</td></tr>"_s.arg(i + 1).arg(metrics.tm30Rfi[i], 0, 'f', 1);
    }
    report += u"<h3>Color vector graphic</h3><svg viewBox='0 0 300 300' width='300' role='img' aria-label='Normalized hue-bin averages'>"_s;
    report += u"<path d='M20 150h260 M150 20v260' stroke='#ddd'/><polygon points='%1' fill='none' stroke='#666' stroke-dasharray='4 3'/>"
               "<polygon points='%2' fill='none' stroke='#17669d' stroke-width='2'/></svg><p>Dashed gray: reference. Blue: measured source.</p>"_s.arg(reference, test);
    return report + u"<table><tr><th>Hue bin</th><th>Local fidelity Rf,hj</th></tr>"_s + rows + u"</table>"_s;
}

}

QString Capture::save(const SpdData &measurement, const QString &documents)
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

    const QJsonObject metadata{
        {u"device"_s, measurement.deviceId},
        {u"measured_at_utc"_s, measurement.date.toUTC().toString(Qt::ISODateWithMs)},
        {u"exposure_ms"_s, measurement.exposureMs > 0 ? QJsonValue(round(measurement.exposureMs * 1000) / 1000) : QJsonValue()},
        {u"exposure_mode"_s, measurement.exposureMode},
        {u"exposure_status"_s, measurement.exposureStatus},
        {u"samples"_s, spd.size()},
        {u"first_nm"_s, spd.first().first},
        {u"last_nm"_s, spd.last().first}
    };
    writeFile(staging, u"measurement.json"_s, QJsonDocument(metadata).toJson());

    QString report = u"<!doctype html><html lang='en'><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>"
                      "<title>Spectrum and TM-30 report</title><style>body{font:16px system-ui;max-width:48rem;margin:2rem auto;padding:0 1rem}"
                      "svg{max-width:100%;height:auto}th,td{padding:.15em 1em;text-align:right}</style><h1>Spectrum measurement</h1>"_s;
    report += u"<p>%1<br>%2</p>"_s.arg(measurement.deviceId.toHtmlEscaped(), measurement.date.toUTC().toString(Qt::ISODateWithMs));
    if (measurement.exposureMs > 0)
        report += u"<p>Exposure %1 ms &nbsp; %2 &nbsp; %3</p>"_s.arg(measurement.exposureMs).arg(measurement.exposureMode.toHtmlEscaped(), measurement.exposureStatus.toHtmlEscaped());
    report += u"<h2>Spectral irradiance</h2><svg viewBox='0 0 600 150' width='600' role='img' aria-label='Full measured spectrum'>"
               "<polyline points='%1' fill='none' stroke='#17669d' stroke-width='1.5'/></svg>"
               "<p>%2–%3 nm · %4 samples · peak %5 W m⁻² nm⁻¹</p><h2>IES TM-30-18</h2>"_s
        .arg(points).arg(spd.first().first).arg(spd.last().first).arg(spd.size()).arg(peak);
    report += tm30(spd);
    writeFile(staging, u"report.html"_s, (report + u"</html>"_s).toUtf8());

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
