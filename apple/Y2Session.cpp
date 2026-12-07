#include "Y2Session.h"
#include "TorchBearerWorker.hpp"
#include "Capture.hpp"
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

struct Y2Session
{
    mutex lock;
    shared_ptr<SpdData> latest;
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
    shared_ptr<SpdData> data;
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
    worker->setParam(u"running"_s, u"continuous"_s);
    QObject::connect(worker, &SpectrometerWorker::newSpdData, worker,
        [session](const shared_ptr<SpdData> &data) {
            if (!data->nativeSpd.isEmpty())
            {
                scoped_lock guard(session->lock);
                session->latest = data;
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
    scoped_lock guard(session->lock);
    auto data = std::exchange(session->latest, {});
    if (!data)
        return nullptr;
    return new Y2Reading{data, data->deviceId.toUtf8(), data->exposureStatus.toUtf8(), {}};
}

Y2ReadingInfo y2_reading_info(const Y2Reading *reading)
{
    return {reading->device.constData(), reading->exposureStatus.constData(),
            reading->data->exposureMs, size_t(reading->data->nativeSpd.size())};
}

Y2Sample y2_sample(const Y2Reading *reading, size_t index)
{
    const auto &[nm, value] = reading->data->nativeSpd.at(qsizetype(index));
    return {nm, value};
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
        const QString name = Capture::save(*reading->data, parent);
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
