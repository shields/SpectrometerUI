#include "Y2Session.h"
#include "TorchBearerWorker.hpp"
#include "Capture.hpp"
#include "Tm30Report.hpp"
#include "Metrics.hpp"
#include <QCoreApplication>
#include <QPointer>

namespace {

void initializeQt()
{
    static int argc = 1;
    static char name[] = "SpectrometerUI";
    static char *argv[] = {name, nullptr};
    if (!QCoreApplication::instance())
    {
        static QCoreApplication application(argc, argv);
    }
}

}

struct Y2Frame
{
    shared_ptr<const SpdData> data;
    shared_ptr<const Tm30::Report> report;
};

struct Y2Session
{
    mutex lock;
    Y2Frame latest;
    QByteArray error;
    QPointer<TorchBearerWorker> worker;
};

namespace {

vector<Y2Session *> openSessions;
vector<Y2Session *> closedSessions;

void deleteFinishedSessions()
{
    erase_if(closedSessions, [](Y2Session *session) {
        if (session->worker && !session->worker->isFinished())
            return false;
        delete session->worker.data();
        delete session;
        return true;
    });
}

}

struct Y2Reading
{
    shared_ptr<const SpdData> data;
    shared_ptr<const Tm30::Report> report;
    array<double, 2 * Tm30::BIN_COUNT> cvgReference;
    array<double, 2 * Tm30::BIN_COUNT> cvgTest;
    QByteArray device;
    QByteArray exposureStatus;
    QByteArray result;
};

const char *y2_serial_ports()
{
    initializeQt();
    deleteFinishedSessions();
    static QByteArray ports;
#ifdef USE_QT_SERIAL_PORT
    ports = (QSerialPortInfo::availablePorts() | views::filter([](const QSerialPortInfo &info) {
#ifdef Q_OS_DARWIN
        if (!info.portName().startsWith(u"cu."_sv))
            return false;
#endif
        return info.vendorIdentifier() == 0x1a86 && info.productIdentifier() == 0x7523;
    }) | views::transform([](const QSerialPortInfo &info) {
        return info.portName();
    }) | ranges::to<QStringList>()).join(u'\n').toUtf8();
#endif
    return ports.constData();
}

Y2Session *y2_open(const char *port)
{
#ifdef USE_QT_SERIAL_PORT
    if (!port || !*port)
        return nullptr;
#endif
    initializeQt();
    deleteFinishedSessions();
    auto session = new Y2Session;
    auto worker = new TorchBearerWorker;
    session->worker = worker;
    worker->setParam(u"device"_s, QString::fromUtf8(port));
    worker->setParam(u"autoexposure"_s, true);
    worker->setParam(u"running"_s, u"continuous"_s);
    QObject::connect(worker, &SpectrometerWorker::newSpdData, worker,
        [session](const shared_ptr<SpdData> &data) {
            if (!data->nativeSpd.empty())
            {
                auto report = make_shared<const Tm30::Report>(Tm30::report(*data));
                scoped_lock guard(session->lock);
                session->latest = {data, std::move(report)};
            }
        }, Qt::DirectConnection);
    QObject::connect(worker, &SpectrometerWorker::errorMesssage, worker,
        [session](const QString &error) {
            scoped_lock guard(session->lock);
            session->error = error.toUtf8();
        }, Qt::DirectConnection);
    worker->begin();
    openSessions.push_back(session);
    return session;
}

void y2_stop(Y2Session *session)
{
    if (session->worker)
        session->worker->requestClose();
}

int y2_finished(const Y2Session *session)
{
    return !session->worker || session->worker->isFinished();
}

const char *y2_error(Y2Session *session)
{
    scoped_lock guard(session->lock);
    return session->error.isEmpty() ? nullptr : session->error.constData();
}

void y2_close(Y2Session *session)
{
    if (session->worker)
        session->worker->requestClose();
    erase(openSessions, session);
    closedSessions.push_back(session);
    deleteFinishedSessions();
}

void y2_stop_all()
{
    ranges::for_each(openSessions, y2_stop);
}

int y2_all_finished()
{
    deleteFinishedSessions();
    return closedSessions.empty() && ranges::all_of(openSessions, y2_finished);
}

Y2Reading *y2_take_reading(Y2Session *session)
{
    Y2Frame frame;
    {
        scoped_lock guard(session->lock);
        frame = std::exchange(session->latest, {});
    }
    if (!frame.data)
        return nullptr;
    auto reading = new Y2Reading{frame.data, frame.report, {}, {}, frame.data->deviceId.toUtf8(), frame.data->exposureStatus.toUtf8(), {}};
    for (int bin = 0; bin < Tm30::BIN_COUNT; ++bin)
    {
        tie(reading->cvgReference[2 * bin], reading->cvgReference[2 * bin + 1]) = frame.report->details.cvgReference[bin];
        tie(reading->cvgTest[2 * bin], reading->cvgTest[2 * bin + 1]) = frame.report->details.cvgTest[bin];
    }
    return reading;
}

Y2ReadingInfo y2_reading_info(const Y2Reading *reading)
{
    return {reading->device.constData(), reading->exposureStatus.constData(),
            reading->data->exposureMs, size_t(reading->data->nativeSpd.size())};
}

Y2Sample y2_sample(const Y2Reading *reading, size_t index)
{
    const auto &[nm, value] = reading->data->nativeSpd.at(size_t(index));
    return {nm, value};
}

static_assert(Y2_TM30_OK == int(Tm30::Status::Ok));
static_assert(Y2_TM30_BINS == Tm30::BIN_COUNT);
static_assert(Y2_TM30_SAMPLES == Tm30::SAMPLE_COUNT);
static_assert(Y2_TM30_POINTS == g_limitedVisSize);
static_assert(Y2_CRI_SAMPLES == Tm30::CRI_SAMPLE_COUNT);
static_assert(Y2_METRICS_OK == int(Metrics::Status::Ok));

Y2Tm30 y2_reading_tm30(const Y2Reading *reading)
{
    const auto &report = *reading->report;
    if (report.status != Tm30::Status::Ok)
        return {.status = int(report.status), .reason = Tm30::reason(report.status, *reading->data)};
    const auto &d = report.details;
    return {
        .status = Y2_TM30_OK,
        .reason = nullptr,
        .cct = report.cct,
        .duv = report.duv,
        .x = report.x,
        .y = report.y,
        .u = report.u,
        .v = report.v,
        .ra = report.ra,
        .r9 = report.r9,
        .rf = d.rf,
        .rg = d.rg,
        .rf_hj = d.rfHj.data(),
        .rcs_hj = d.rcsHj.data(),
        .rhs_hj = d.rhsHj.data(),
        .cvg_reference_xy = reading->cvgReference.data(),
        .cvg_test_xy = reading->cvgTest.data(),
        .rf_ces = d.rfCes.data(),
        .cri_r = report.criR.data(),
        .test_spd = d.test.data(),
        .reference_spd = d.reference.data(),
    };
}

static Y2Color color(const Tm30::Rgb &rgb)
{
    return {rgb[0], rgb[1], rgb[2]};
}

Y2Color y2_bin_color(int bin)
{
    return color(Tm30::binColor(bin));
}

Y2Color y2_sample_color(int sample)
{
    return color(Tm30::sampleColors().at(size_t(sample)));
}

Y2Color y2_cri_color(int sample)
{
    return color(Tm30::criSampleColors().at(size_t(sample)));
}

Y2Metrics y2_reading_metrics(const Y2Reading *reading)
{
    const auto metrics = Metrics::report(*reading->data, *reading->data);
    if (metrics.status != Metrics::Status::Ok)
        return {.status = int(metrics.status), .reason = Metrics::reason(metrics.status, *reading->data)};
    return {
        .status = Y2_METRICS_OK,
        .reason = nullptr,
        .illuminance = metrics.illuminance,
        .irradiance = metrics.irradiance,
        .min_nm = metrics.minNm,
        .max_nm = metrics.maxNm,
        .x = metrics.x,
        .y = metrics.y,
        .u = metrics.u,
        .v = metrics.v,
        .cct = metrics.cct,
        .duv = metrics.duv,
        .peak_nm = metrics.peakWavelength,
        .dominant_nm = metrics.dominantWavelength,
        .sp_ratio = metrics.spRatio,
        .melanopic_edi = metrics.melanopicEdi,
        .melanopic_der = metrics.melanopicDer,
        .blue_light_hazard = metrics.blueLightHazard,
        .blue_light_efficacy = metrics.blueLightEfficacy,
        .par = metrics.par,
        .ppfd = metrics.ppfd,
    };
}

void y2_release_reading(Y2Reading *reading)
{
    delete reading;
}

const char *y2_save_reading(Y2Reading *reading, const char *directory, const char **error)
{
    *error = nullptr;
    try
    {
        const QString parent = QString::fromUtf8(directory);
        const QString name = Capture::save(*reading->data, parent, reading->report.get());
        reading->result = QDir(parent).filePath(u"Captures/"_s + name).toUtf8();
        return reading->result.constData();
    }
    catch (const std::exception &e)
    {
        reading->result = e.what();
        *error = reading->result.constData();
        return nullptr;
    }
}
