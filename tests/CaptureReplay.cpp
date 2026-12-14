#include <QtTest>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include "Capture.hpp"
#include "apple/Y2Session.h"
#include "TorchBearerWorker.hpp"
#include <QSocketNotifier>
#include <QTemporaryDir>
#include <QElapsedTimer>
#include <QTimer>
#include <fcntl.h>
#include <poll.h>
#include <sys/select.h>
#include <unistd.h>
#include <termios.h>

static QByteArray response(char command, QByteArray payload)
{
    QByteArray packet("\xcc\x81", 2);
    const uint32_t size = qToLittleEndian<uint32_t>(payload.size() + 9);
    packet.append(reinterpret_cast<const char *>(&size), 3);
    packet.append(command);
    packet.append(payload);
    uint8_t sum = 0;
    for (char value : packet)
        sum += uint8_t(value);
    packet.append(char(sum));
    return packet + "\r\n";
}

static QByteArray measurement(int first, int count)
{
    constexpr uint32_t exposureUs = 30000;
    constexpr uint32_t exposureBits = bit_cast<uint32_t>(30.0f);
    constexpr uint32_t serial = 0x9d672401;
    constexpr uint64_t info = 0x1234abcd9876;
    const uint32_t common = qbswap(exposureBits) ^ uint32_t(info >> 16);
    const uint16_t keyA = uint16_t(common ^ ((exposureBits ^ serial) >> 16) ^ serial ^ info);
    const uint16_t keyB = uint16_t((common >> 16) ^ exposureBits ^ serial);
    QByteArray payload;
    QDataStream out(&payload, QIODevice::WriteOnly);
    out.setByteOrder(QDataStream::LittleEndian);
    out << quint8(0) << exposureUs << qToBigEndian<quint16>(8848 ^ 6) << serial << quint64(info);
    for (int i = 0; i < count; ++i)
        out << quint16((first + i) ^ (i < count / 2 ? keyA : keyB));
    return response(0x33, payload);
}

static QByteArray readFile(const QDir &dir, const QString &name)
{
    QFile file(dir.filePath(name));
    return file.open(QFile::ReadOnly) ? file.readAll() : QByteArray();
}

struct FakePort
{
    QFile master;
    QFile slave;
    int fd = -1;
    QString name;
};

static void openFakePort(FakePort &port)
{
    port.fd = posix_openpt(O_RDWR | O_NOCTTY);
    QVERIFY(port.fd >= 0);
    QCOMPARE(fcntl(port.fd, F_SETFL, fcntl(port.fd, F_GETFL) | O_NONBLOCK), 0);
    QVERIFY(port.master.open(port.fd, QIODevice::ReadWrite | QIODevice::Unbuffered, QFileDevice::AutoCloseHandle));
    QCOMPARE(grantpt(port.fd), 0);
    QCOMPARE(unlockpt(port.fd), 0);
    port.name = QString::fromLocal8Bit(ptsname(port.fd));
    port.slave.setFileName(port.name);
    QVERIFY(port.slave.open(QIODevice::ReadWrite));
    termios settings{};
    QCOMPARE(tcgetattr(port.slave.handle(), &settings), 0);
    cfmakeraw(&settings);
    QCOMPARE(tcsetattr(port.slave.handle(), TCSANOW, &settings), 0);
}

class CaptureReplay : public QObject
{
    Q_OBJECT

private slots:
    void replay_data()
    {
        QTest::addColumn<QString>("error");
        QTest::addColumn<bool>("native");
        QTest::addColumn<bool>("streamingAtOpen");
        QTest::addColumn<bool>("silentStop");
        QTest::addColumn<bool>("lostStop");
        QTest::addColumn<int>("damagedFrames");
        QTest::addColumn<bool>("falseHeader");
        QTest::newRow("complete") << QString() << false << false << false << false << 0 << false;
        QTest::newRow("native") << QString() << true << false << false << false << 0 << false;
        QTest::newRow("native-damaged") << QString() << true << false << false << false << 1 << false;
        QTest::newRow("native-damaged-false-header") << QString() << true << false << false << false << 1 << true;
        QTest::newRow("native-damaged-repeatedly") << u"checksum"_s << true << false << false << false << 3 << false;
        QTest::newRow("short") << u"Spectrum length"_s << false << false << false << false << 0 << false;
        QTest::newRow("damaged") << QString() << false << false << false << false << 2 << false;
        QTest::newRow("silent-stop") << QString() << false << false << true << false << 0 << false;
        QTest::newRow("native-silent-stop") << QString() << true << false << true << false << 0 << false;
        QTest::newRow("streaming") << QString() << false << true << false << false << 0 << false;
        QTest::newRow("native-streaming") << QString() << true << true << false << false << 0 << false;
        QTest::newRow("native-streaming-silent-stop") << QString() << true << true << true << false << 0 << false;
        QTest::newRow("native-streaming-lost-stop") << QString() << true << true << false << true << 0 << false;
    }

    void replay()
    {
        QFETCH(QString, error);
        QFETCH(bool, native);
        QFETCH(bool, streamingAtOpen);
        QFETCH(bool, silentStop);
        QFETCH(bool, lostStop);
        QFETCH(int, damagedFrames);
        QFETCH(bool, falseHeader);
        QTemporaryDir output;
        QVERIFY(output.isValid());
        FakePort pty;
        openFakePort(pty);
        if (QTest::currentTestFailed())
            return;
        const int fd = pty.fd;
        const QString &port = pty.name;

        const QByteArray baseline = measurement(0, 661);
        const QByteArray actual = measurement(1000, error == u"Spectrum length"_sv ? 660 : 661);
        const QByteArray damaged =
            actual.first(600) + (falseHeader ? QByteArray::fromHex("cc81004000") : QByteArray()) + actual.sliced(615);

        QByteArray commands;
        auto send = [&](const QByteArray &packet) {
            qsizetype offset = 0;
            while (offset < packet.size())
            {
                const auto n = ::write(fd, packet.constData() + offset, packet.size() - offset);
                if (n < 0 && errno == EINTR)
                    continue;
                if (n < 0 && errno == EAGAIN)
                {
                    fd_set writable;
                    FD_ZERO(&writable);
                    FD_SET(fd, &writable);
                    timeval timeout{5, 0};
                    QVERIFY2(::select(fd + 1, nullptr, &writable, nullptr, &timeout) == 1, "The worker stopped reading");
                    continue;
                }
                QVERIFY(n > 0);
                offset += n;
            }
        };
        QSocketNotifier ready(fd, QSocketNotifier::Read);
        uint8_t exposureMode = 0;
        bool streaming = streamingAtOpen;
        bool stopping = false;
        bool stopLost = false;
        bool stoppedWhileLive = false;
        bool sending = false;
        bool sendingSteadily = false;
        QElapsedTimer sendingFor;
        QElapsedTimer sinceChunk;
        QByteArray heldReplies;
        QByteArray outgoing;
        bool outgoingIsLast = false;
        QTimer pacer;
        pacer.setInterval(5);
        QObject::connect(&pacer, &QTimer::timeout, &ready, [&] {
            constexpr qsizetype chunk = 70;
            if (sinceChunk.restart() >= 20)
                sendingSteadily = false;
            send(outgoing.first(min(chunk, outgoing.size())));
            outgoing.remove(0, chunk);
            if (!outgoing.isEmpty())
                return;
            pacer.stop();
            if (outgoingIsLast)
                streaming = stopping = false;
            sending = false;
            send(std::exchange(heldReplies, {}));
        });
        auto transmit = [&](const QByteArray &frame, bool last) {
            sending = true;
            sendingSteadily = true;
            sendingFor.start();
            sinceChunk.start();
            outgoing = frame;
            outgoingIsLast = last;
            pacer.start();
        };
        QTimer staleStream;
        QObject::connect(&staleStream, &QTimer::timeout, &ready, [&] {
            if (!stopping)
            {
                transmit(baseline, false);
                return;
            }
            staleStream.stop();
            transmit(silentStop ? baseline : response(4, baseline.mid(6, baseline.size() - 9)), true);
        });
        if (streamingAtOpen)
        {
            transmit(baseline, false);
            staleStream.start(300);
        }
        QObject::connect(&ready, &QSocketNotifier::activated, this, [&] {
            char bytes[256];
            const auto n = ::read(fd, bytes, sizeof(bytes));
            if (n < 0 && errno == EAGAIN)
                return;
            QVERIFY(n > 0);
            commands.append(bytes, n);
            while (commands.size() >= 6)
            {
                const auto size = static_cast<uint8_t>(commands[2]);
                QVERIFY(size >= 9 && size <= 16);
                if (commands.size() < size)
                    break;
                const auto command = commands.left(size);
                commands.remove(0, size);
                QCOMPARE(command.left(2), QByteArray::fromHex("cc01"));
                QCOMPARE(command.right(2), QByteArray("\r\n"));
                uint8_t sum = 0;
                for (char b : QByteArrayView(command).first(size - 3))
                    sum += uint8_t(b);
                QCOMPARE(sum, uint8_t(command[size - 3]));
                QVERIFY2(!streaming || size == 9, "A command with a payload desynchronizes a streaming Y2");
                const bool steady = sendingSteadily && sinceChunk.elapsed() < 20;
                QVERIFY2(!sending || !steady || sendingFor.elapsed() < 50, "A command reached the Y2 while it was sending a spectrum");
                if (streaming && command[5] != 4 && !(lostStop && staleStream.isActive() && !stopping))
                    continue;
                QByteArray payload;
                switch (uint8_t(command[5]))
                {
                    case 8: payload = "Y21B7W10034CCPD"; break;
                    case 15: payload = QByteArray::fromHex("5401e803"); break;
                    case 13: payload = QByteArray::fromHex("30750000"); break;
                    case 11: payload = QByteArray(1, char(exposureMode)); break;
                    case 10:
                        QCOMPARE(int(command.size()), 10);
                        exposureMode = uint8_t(command[6]);
                        break;
                    case 4:
                        if (lostStop && staleStream.isActive() && !stopLost)
                        {
                            stopLost = true;
                            continue;
                        }
                        if (streaming && !stopping)
                        {
                            stopping = true;
                            if (!staleStream.isActive())
                            {
                                stoppedWhileLive = true;
                                QTimer::singleShot(20, &ready, [&] {
                                    if (!silentStop)
                                        send(response(4, baseline.mid(6, baseline.size() - 9)));
                                    streaming = stopping = false;
                                });
                            }
                        }
                        continue;
                    case 0x33:
                        QCOMPARE(int(exposureMode), native ? 1 : 0);
                        streaming = true;
                        send(baseline.left(4));
                        QTimer::singleShot(10, &ready, [&] {
                            send(baseline.mid(4) + damaged.repeated(damagedFrames) + actual);
                        });
                        continue;
                    default: QFAIL("Unexpected device command");
                }
                if (sending)
                    heldReplies += response(command[5], payload);
                else
                    send(response(command[5], payload));
            }
        });
        if (streamingAtOpen)
        {
            QSocketNotifier unread(pty.slave.handle(), QSocketNotifier::Read);
            QObject::connect(&unread, &QSocketNotifier::activated, &ready, [&] {
                char bytes[4096];
                QVERIFY(::read(pty.slave.handle(), bytes, sizeof(bytes)) > 0);
            });
            QTest::qWait(360);
        }

        QString failure;
        QString capture;
        if (native)
        {
            unique_ptr<Y2Session, decltype(&y2_close)> session(y2_open(qUtf8Printable(port)), y2_close);
            unique_ptr<Y2Reading, decltype(&y2_release_reading)> selected(nullptr, y2_release_reading);
            auto received = [&] {
                if (auto frame = y2_take_reading(session.get()))
                    selected.reset(frame);
                return selected && y2_sample(selected.get(), 0).irradiance == double(1000 / 1e6f);
            };
            QTRY_VERIFY_WITH_TIMEOUT(received() || y2_finished(session.get()), 12000);
            if (error.isEmpty())
            {
                QVERIFY(selected);
                const auto info = y2_reading_info(selected.get());
                QCOMPARE(info.count, 661u);
                QCOMPARE(info.device, "Y21B7W10034CCPD");
                QCOMPARE(info.exposure_ms, 30.);
                QCOMPARE(y2_sample(selected.get(), 660).wavelength, 1000.);
                const auto tm30 = y2_reading_tm30(selected.get());
                QCOMPARE(tm30.status, int(Y2_TM30_OK));
                for (const auto *array : {tm30.rf_hj, tm30.rcs_hj, tm30.rhs_hj, tm30.cvg_reference_xy, tm30.cvg_test_xy,
                                          tm30.rf_ces, tm30.cri_r, tm30.test_spd, tm30.reference_spd})
                    QVERIFY(array);
                QCOMPARE(tm30.cri_r[8], tm30.r9);
                SpdData rebuilt;
                rebuilt.setExposure({}, {}, u"NORMAL"_s);
                for (size_t i = 0; i < info.count; ++i)
                {
                    const auto sample = y2_sample(selected.get(), i);
                    rebuilt.nativeSpd.push_back({sample.wavelength, sample.irradiance});
                }
                const auto direct = Tm30::report(rebuilt);
                QCOMPARE(direct.status, Tm30::Status::Ok);
                QVERIFY(qAbs(tm30.rf - direct.details.rf) <= 1e-12);
                QVERIFY(qAbs(tm30.rg - direct.details.rg) <= 1e-12);
                QVERIFY(qAbs(tm30.cct - direct.cct) <= 1e-12);
                for (int i = 0; i < Y2_CRI_SAMPLES; ++i)
                    QVERIFY(qAbs(tm30.cri_r[i] - direct.criR[i]) <= 1e-12);
                const auto metrics = y2_reading_metrics(selected.get());
                QCOMPARE(metrics.status, int(Y2_METRICS_OK));
                QVERIFY(metrics.reason == nullptr);
                double irradiance = 0.0;
                for (size_t i = 1; i < rebuilt.nativeSpd.size(); ++i)
                    irradiance += (rebuilt.nativeSpd[i].first - rebuilt.nativeSpd[i - 1].first)
                        * (rebuilt.nativeSpd[i].second + rebuilt.nativeSpd[i - 1].second) / 2.0;
                QVERIFY(qAbs(metrics.irradiance - irradiance) <= 1e-12 * irradiance);
                QCOMPARE(metrics.min_nm, 340.);
                QCOMPARE(metrics.max_nm, 1000.);
                for (const double value : {metrics.illuminance, metrics.melanopic_edi, metrics.melanopic_der, metrics.sp_ratio,
                                           metrics.blue_light_hazard, metrics.blue_light_efficacy, metrics.par, metrics.ppfd})
                    QVERIFY(isfinite(value) && value > 0.0);
                QVERIFY(qAbs(metrics.cct - tm30.cct) < 1.0);
                const auto criColor = y2_cri_color(13);
                const auto expectedCri = Tm30::criSampleColors()[13];
                QCOMPARE(int(criColor.red), int(expectedCri[0]));
                QCOMPARE(int(criColor.green), int(expectedCri[1]));
                QCOMPARE(int(criColor.blue), int(expectedCri[2]));
                const auto bin = y2_bin_color(0);
                const auto expectedBin = Tm30::binColor(0);
                QCOMPARE(int(bin.red), int(expectedBin[0]));
                QCOMPARE(int(bin.green), int(expectedBin[1]));
                QCOMPARE(int(bin.blue), int(expectedBin[2]));
                const auto sampleColor = y2_sample_color(98);
                const auto expectedSample = Tm30::sampleColors()[98];
                QCOMPARE(int(sampleColor.red), int(expectedSample[0]));
                QCOMPARE(int(sampleColor.green), int(expectedSample[1]));
                QCOMPARE(int(sampleColor.blue), int(expectedSample[2]));
                send(baseline);
                bool advanced = false;
                auto nextFrame = [&] {
                    if (auto frame = y2_take_reading(session.get()))
                    {
                        advanced = y2_sample(frame, 0).irradiance == 0.;
                        y2_release_reading(frame);
                    }
                    return advanced;
                };
                QTRY_VERIFY_WITH_TIMEOUT(nextFrame(), 3000);
                y2_stop_all();
                send(baseline);
                QTRY_VERIFY_WITH_TIMEOUT(y2_all_finished(), 12000);
                QVERIFY(stoppedWhileLive);
            }
            QTRY_VERIFY_WITH_TIMEOUT(y2_finished(session.get()), 12000);
            failure = QString::fromUtf8(y2_error(session.get()));
            session.reset();
            if (error.isEmpty())
            {
                const char *saveError = nullptr;
                const auto folder = y2_save_reading(selected.get(), qUtf8Printable(output.path()), &saveError);
                QVERIFY2(folder, saveError);
                capture = QFileInfo(QString::fromUtf8(folder)).fileName();
            }
        }
        else
        {
            QPointer<TorchBearerWorker> worker = new TorchBearerWorker;
            worker->setParam(u"device"_s, port);
            worker->setParam(u"min"_s, 470);
            worker->setParam(u"max"_s, 630);
            int received = 0;
            bool stopped = false;
            QObject::connect(worker, &SpectrometerWorker::newSpdData, &ready, [&](const shared_ptr<SpdData> &data) {
                if (data->deviceId.isEmpty())
                    return;
                if (data->nativeSpd.empty())
                    worker->setParam(u"running"_s, u"continuous"_s);
                else if (++received == 2)
                {
                    QCOMPARE(int(data->spd.size()), 161);
                    capture = Capture::save(*data, output.path());
                    worker->setParam(u"running"_s, QVariant());
                    send(actual);
                }
            });
            QObject::connect(worker, &SpectrometerWorker::commandsFinished, &ready, [&] {
                if (received >= 2)
                    stopped = true;
            });
            QObject::connect(worker, &SpectrometerWorker::errorMesssage, &ready, [&](const QString &msg) { failure = msg; });
            worker->begin();
            QTRY_VERIFY_WITH_TIMEOUT(stopped || !failure.isEmpty(), 12000);
            QVERIFY(!error.isEmpty() || stoppedWhileLive);
            if (worker)
                delete worker.data();
        }

        if (!error.isEmpty())
        {
            QVERIFY2(failure.contains(error), qPrintable(failure));
            QVERIFY(capture.isEmpty());
            return;
        }
        QVERIFY2(failure.isEmpty(), qPrintable(failure));
        const QDir dir(output.filePath(u"Captures/"_s + capture));
        QVERIFY(QFileInfo(dir.path()).permissions().testFlags(QFile::ReadOther | QFile::ExeOther));
        QCOMPARE(readFile(dir, u"device-frame.bin"_s), actual);
        const auto csv = readFile(dir, u"spectrum.csv"_s).trimmed().split('\n');
        QCOMPARE(csv.size(), 662);
        QCOMPARE(csv.first(), QByteArray("wavelength_nm,spectral_irradiance_W_m-2_nm-1"));
        for (int i = 0; i < 661; ++i)
        {
            const auto row = csv[i + 1].split(',');
            QCOMPARE(row.size(), 2);
            QCOMPARE(row[0].toInt(), 340 + i);
            QCOMPARE(row[1].toDouble(), double((1000 + i) / 1e6f));
        }
        const auto meta = QJsonDocument::fromJson(readFile(dir, u"measurement.json"_s)).object();
        QCOMPARE(meta.value(u"samples"_s).toInt(), 661);
        QCOMPARE(meta.value(u"exposure_ms"_s).toDouble(), 30.);
        const auto report = readFile(dir, u"report.html"_s);
        for (const auto *label : {"661 samples", "Rf", "Rg", "Color vector graphic", "Local chroma shift", "Local hue shift",
                                  "Local color fidelity", "Rf,CES", "Relative power (equal luminance)", "NORMAL",
                                  "R1-R14", "Light metrics", "Illuminance (lx)", "Melanopic EDI (lx)", "PPFD"})
            QVERIFY2(report.contains(label), label);
        QVERIFY(report.contains(native ? "between 340 and 1000 nm" : "between 470 and 630 nm"));
        QVERIFY(report.contains(native ? "automatic" : "manual"));
        QCOMPARE(meta.value(u"exposure_mode"_s).toString(), native ? u"automatic"_s : u"manual"_s);
        QCOMPARE(report.count("<figure"), 7);
        QVERIFY(!report.contains("<script"));
        QVERIFY(!report.contains("http"));
        const auto tm30 = meta.value(u"tm30"_s).toObject();
        QCOMPARE(tm30.value(u"status"_s).toString(), u"ok"_s);
        for (const auto *key : {"rf", "rg", "cct", "duv"})
            QVERIFY2(isfinite(tm30.value(QString::fromLatin1(key)).toDouble(qQNaN())), key);
        QCOMPARE(tm30.value(u"cri_r"_s).toArray().size(), 14);
        const auto metrics = meta.value(u"metrics"_s).toObject();
        QCOMPARE(metrics.value(u"status"_s).toString(), u"ok"_s);
        QCOMPARE(metrics.value(u"first_nm"_s).toDouble(), native ? 340. : 470.);
        QCOMPARE(metrics.value(u"last_nm"_s).toDouble(), native ? 1000. : 630.);
        for (const auto *key : {"illuminance_lx", "irradiance_W_m-2", "melanopic_edi_lx", "ppfd_umol_m-2_s-1"})
            QVERIFY2(metrics.value(QString::fromLatin1(key)).toDouble(qQNaN()) > 0.0, key);
    }

    void unavailable()
    {
        QTemporaryDir output;
        QVERIFY(output.isValid());
        SpdData measurement;
        measurement.deviceId = u"Y2 <test>"_s;
        measurement.setExposure({}, {}, u"NORMAL"_s);
        measurement.date = QDateTime(QDate(2026, 1, 2), QTime(3, 4, 5), QTimeZone::utc());
        for (int nm = 340; nm <= 1000; ++nm)
            measurement.nativeSpd.push_back({nm, 0.0});
        const auto capture = Capture::save(measurement, output.path());
        const QDir dir(output.filePath(u"Captures/"_s + capture));
        const auto report = QString::fromUtf8(readFile(dir, u"report.html"_s));
        QVERIFY(report.contains(QString::fromUtf8(Tm30::reason(Tm30::Status::NoSignal, measurement)).toHtmlEscaped()));
        QVERIFY(report.contains(u"Y2 &lt;test&gt;"_s));
        QVERIFY(!report.contains(u"<figure"_s));
        QVERIFY(!report.contains(u"<script"_s));
        const auto meta = QJsonDocument::fromJson(readFile(dir, u"measurement.json"_s)).object();
        QCOMPARE(meta.value(u"tm30"_s).toObject().value(u"status"_s).toString(), u"no_signal"_s);
        QCOMPARE(meta.value(u"metrics"_s).toObject().value(u"status"_s).toString(), u"no_signal"_s);
    }

    void noise()
    {
        FakePort pty;
        openFakePort(pty);
        if (QTest::currentTestFailed())
            return;
        const int fd = pty.fd;
        const QString &port = pty.name;

        const QByteArray garbage(4096, 'U');
        QTimer flood;
        QSocketNotifier ready(fd, QSocketNotifier::Read);
        QObject::connect(&flood, &QTimer::timeout, &flood, [&] {
            const auto n = ::write(fd, garbage.constData(), garbage.size());
            Q_UNUSED(n)
        });
        QObject::connect(&ready, &QSocketNotifier::activated, this, [&] {
            char bytes[256];
            if (::read(fd, bytes, sizeof(bytes)) > 0 && !flood.isActive())
                flood.start(5);
        });

        QString failure;
        QPointer<TorchBearerWorker> worker = new TorchBearerWorker;
        worker->setParam(u"device"_s, port);
        QObject::connect(worker, &SpectrometerWorker::errorMesssage, &ready, [&](const QString &msg) { failure = msg; });
        worker->begin();
        QTRY_VERIFY_WITH_TIMEOUT(!failure.isEmpty(), 12000);
        QVERIFY2(failure.contains(u"not a valid message"_sv), qPrintable(failure));
        flood.stop();
        if (worker)
            delete worker.data();
    }

    void continuousLine()
    {
        FakePort pty;
        openFakePort(pty);
        if (QTest::currentTestFailed())
            return;
        const int fd = pty.fd;

        const QByteArray frame = measurement(0, 661);
        atomic<bool> done = false;
        atomic<bool> commanded = false;
        std::thread device([&] {
            qsizetype offset = 0;
            while (!done)
            {
                pollfd ready{fd, POLLIN | POLLOUT, 0};
                if (::poll(&ready, 1, 5) <= 0)
                    continue;
                char bytes[256];
                if ((ready.revents & POLLIN) && ::read(fd, bytes, sizeof(bytes)) > 0)
                    commanded = true;
                if (ready.revents & POLLOUT)
                {
                    const auto n = ::write(fd, frame.constData() + offset, frame.size() - offset);
                    if (n > 0)
                        offset = (offset + n) % frame.size();
                }
            }
        });
        auto joinDevice = qScopeGuard([&] {
            done = true;
            device.join();
        });

        QString failure;
        QPointer<TorchBearerWorker> worker = new TorchBearerWorker;
        worker->setParam(u"device"_s, pty.name);
        QObject::connect(worker, &SpectrometerWorker::errorMesssage, this, [&](const QString &msg) { failure = msg; });
        worker->begin();
        QTRY_VERIFY_WITH_TIMEOUT(!failure.isEmpty(), 12000);
        QVERIFY2(failure.contains(u"without pausing"_sv), qPrintable(failure));
        QVERIFY2(!commanded, "A command reached a line that never pauses");
        QTRY_VERIFY(!worker);
    }

    void unresponsiveWhileIdle()
    {
        FakePort pty;
        openFakePort(pty);
        if (QTest::currentTestFailed())
            return;
        const int fd = pty.fd;

        QByteArray commands;
        int modeQueries = 0;
        QSocketNotifier ready(fd, QSocketNotifier::Read);
        QObject::connect(&ready, &QSocketNotifier::activated, this, [&] {
            char bytes[256];
            const auto n = ::read(fd, bytes, sizeof(bytes));
            if (n <= 0)
                return;
            commands.append(bytes, n);
            while (commands.size() >= 6 && commands.size() >= static_cast<uint8_t>(commands[2]))
            {
                const auto command = static_cast<uint8_t>(commands[5]);
                commands.remove(0, static_cast<uint8_t>(commands[2]));
                QByteArray payload;
                switch (command)
                {
                    case 8: payload = "Y21B7W10034CCPD"; break;
                    case 15: payload = QByteArray::fromHex("5401e803"); break;
                    case 13: payload = QByteArray::fromHex("30750000"); break;
                    case 11:
                        if (++modeQueries > 1)
                            continue;
                        payload = QByteArray(1, 0);
                        break;
                    default: continue;
                }
                const auto reply = response(char(command), payload);
                QCOMPARE(::write(fd, reply.constData(), reply.size()), reply.size());
            }
        });

        QString failure;
        QPointer<TorchBearerWorker> worker = new TorchBearerWorker;
        worker->setParam(u"device"_s, pty.name);
        QObject::connect(worker, &SpectrometerWorker::errorMesssage, this, [&](const QString &msg) { failure = msg; });
        worker->begin();
        QTRY_VERIFY_WITH_TIMEOUT(modeQueries > 1, 6000);
        QElapsedTimer blocked;
        blocked.start();
        worker->setParam(u"running"_s, QVariant());
        worker->requestClose();
        QVERIFY2(blocked.elapsed() < 500, "Stopping waited for the worker's keep-alive query");
        QTRY_VERIFY_WITH_TIMEOUT(!worker, 12000);
        QVERIFY2(failure.contains(u"Timeout"_sv), qPrintable(failure));
    }

    void automaticExposure_data()
    {
        QTest::addColumn<int>("startMode");
        QTest::addColumn<quint32>("startExposureUs");
        QTest::addColumn<int>("refused");
        QTest::addColumn<QByteArray>("expectedSettings");
        QTest::addColumn<quint32>("expectedExposureUs");
        QTest::addColumn<QString>("error");

        const auto sets = [](const char *hex) { return QByteArray::fromHex(hex); };
        QTest::newRow("manual") << 0 << 30000u << 0 << sets("0a") << 30000u << QString();
        QTest::newRow("manual-too-long") << 0 << 3000000u << 0 << sets("0c0a") << 2000000u << QString();
        QTest::newRow("manual-too-short") << 0 << 500u << 0 << sets("0c0a") << 1000u << QString();
        QTest::newRow("automatic") << 1 << 30000u << 0 << sets("") << 30000u << QString();
        QTest::newRow("automatic-too-short") << 1 << 500u << 0 << sets("0c0a") << 1000u << QString();
        QTest::newRow("refuses-mode") << 0 << 30000u << 10 << sets("0a") << 30000u << u"did not switch to automatic exposure"_s;
        QTest::newRow("refuses-exposure") << 0 << 500u << 12 << sets("0c") << 500u << u"did not accept an exposure time"_s;
    }

    void automaticExposure()
    {
        QFETCH(int, startMode);
        QFETCH(quint32, startExposureUs);
        QFETCH(int, refused);
        QFETCH(QByteArray, expectedSettings);
        QFETCH(quint32, expectedExposureUs);
        QFETCH(QString, error);

        FakePort pty;
        openFakePort(pty);
        if (QTest::currentTestFailed())
            return;
        const int fd = pty.fd;

        QByteArray commands;
        QByteArray settings;
        bool started = false;
        auto mode = uint8_t(startMode);
        quint32 exposureUs = startExposureUs;
        QSocketNotifier ready(fd, QSocketNotifier::Read);
        QObject::connect(&ready, &QSocketNotifier::activated, &ready, [&] {
            char bytes[256];
            const auto n = ::read(fd, bytes, sizeof(bytes));
            if (n <= 0)
                return;
            commands.append(bytes, n);
            while (commands.size() >= 6 && commands.size() >= static_cast<uint8_t>(commands[2]))
            {
                const auto command = commands.left(static_cast<uint8_t>(commands[2]));
                commands.remove(0, command.size());
                const auto type = static_cast<uint8_t>(command[5]);
                QByteArray payload;
                switch (type)
                {
                    case 4: continue;
                    case 8: payload = "Y21B7W10034CCPD"; break;
                    case 15: payload = QByteArray::fromHex("5401e803"); break;
                    case 10:
                        if (refused != 10)
                            mode = uint8_t(command[6]);
                        break;
                    case 11: payload = QByteArray(1, char(mode)); break;
                    case 12:
                        if (refused != 12)
                            exposureUs = qFromLittleEndian<quint32>(command.constData() + 6);
                        break;
                    case 13:
                        payload.resize(4);
                        qToLittleEndian(exposureUs, payload.data());
                        break;
                    default: QFAIL("Unexpected device command");
                }
                if (started)
                    QCOMPARE(int(type), 11);
                else if (type == 10 || type == 12)
                    settings.append(char(type));
                const auto reply = response(char(type), payload);
                QCOMPARE(::write(fd, reply.constData(), reply.size()), reply.size());
            }
        });

        QString failure;
        QPointer<TorchBearerWorker> worker = new TorchBearerWorker;
        worker->setParam(u"device"_s, pty.name);
        worker->setParam(u"autoexposure"_s, true);
        QObject::connect(worker, &SpectrometerWorker::errorMesssage, &ready, [&](const QString &msg) { failure = msg; });
        QObject::connect(worker, &SpectrometerWorker::newSpdData, &ready, [&](const shared_ptr<SpdData> &data) {
            started = started || !data->deviceId.isEmpty();
        });
        worker->begin();
        QTRY_VERIFY_WITH_TIMEOUT(started || !failure.isEmpty(), 12000);
        QVERIFY2(started || !error.isEmpty(), qPrintable(failure));
        QCOMPARE(settings.toHex(), expectedSettings.toHex());
        QCOMPARE(exposureUs, expectedExposureUs);
        if (error.isEmpty())
        {
            QVERIFY2(failure.isEmpty(), qPrintable(failure));
            QCOMPARE(int(mode), 1);
            worker->requestClose();
        }
        else
        {
            QVERIFY2(failure.contains(error), qPrintable(failure));
            QVERIFY(!started);
        }
        QTRY_VERIFY_WITH_TIMEOUT(!worker, 12000);
    }

    void emptyPort()
    {
        QVERIFY(!y2_open(""));
        QVERIFY(!y2_open(nullptr));
    }
};

QTEST_GUILESS_MAIN(CaptureReplay)
#include "CaptureReplay.moc"
