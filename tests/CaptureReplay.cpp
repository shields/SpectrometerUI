#include <QtTest>
#include <QJsonDocument>
#include <QJsonObject>
#include "Capture.hpp"
#include "apple/Y2Session.h"
#include "TorchBearerWorker.hpp"
#include <QSocketNotifier>
#include <QTemporaryDir>
#include <QTimer>
#include <fcntl.h>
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

class CaptureReplay : public QObject
{
    Q_OBJECT

private slots:
    void replay_data()
    {
        QTest::addColumn<QString>("error");
        QTest::addColumn<bool>("native");
        QTest::newRow("complete") << QString() << false;
        QTest::newRow("native") << QString() << true;
        QTest::newRow("native-error") << u"checksum"_s << true;
        QTest::newRow("short") << u"Spectrum length"_s << false;
        QTest::newRow("corrupt") << u"checksum"_s << false;
    }

    void replay()
    {
        QFETCH(QString, error);
        QFETCH(bool, native);
        QTemporaryDir output;
        QVERIFY(output.isValid());
        QFile master;
        const int fd = posix_openpt(O_RDWR | O_NOCTTY);
        QVERIFY(fd >= 0);
        QVERIFY(master.open(fd, QIODevice::ReadWrite | QIODevice::Unbuffered, QFileDevice::AutoCloseHandle));
        QCOMPARE(grantpt(fd), 0);
        QCOMPARE(unlockpt(fd), 0);
        const QString port = QString::fromLocal8Bit(ptsname(fd));
        QFile slave(port);
        QVERIFY(slave.open(QIODevice::ReadWrite));
        termios settings{};
        QCOMPARE(tcgetattr(slave.handle(), &settings), 0);
        cfmakeraw(&settings);
        QCOMPARE(tcsetattr(slave.handle(), TCSANOW, &settings), 0);

        const QByteArray baseline = measurement(0, 661);
        QByteArray actual = measurement(1000, error == u"Spectrum length"_sv ? 660 : 661);
        if (error == u"checksum"_sv)
            actual[actual.size() - 3] ^= 1;

        QByteArray commands;
        auto send = [&](const QByteArray &packet) {
            qsizetype offset = 0;
            while (offset < packet.size())
            {
                const auto n = ::write(fd, packet.constData() + offset, packet.size() - offset);
                if (n < 0 && errno == EINTR)
                    continue;
                QVERIFY(n > 0);
                offset += n;
            }
        };
        QSocketNotifier ready(fd, QSocketNotifier::Read);
        QObject::connect(&ready, &QSocketNotifier::activated, this, [&] {
            char bytes[256];
            const auto n = ::read(fd, bytes, sizeof(bytes));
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
                QByteArray payload;
                switch (uint8_t(command[5]))
                {
                    case 8: payload = "Y21B7W10034CCPD"; break;
                    case 15: payload = QByteArray::fromHex("5401e803"); break;
                    case 13: payload = QByteArray::fromHex("30750000"); break;
                    case 11: payload = QByteArray(1, 0); break;
                    case 4: break;
                    case 0x33:
                        send(baseline.left(4));
                        QTimer::singleShot(10, &ready, [&] {
                            send(baseline.mid(4) + actual);
                        });
                        continue;
                    default: QFAIL("Unexpected device command");
                }
                send(response(command[5], payload));
            }
        });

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
                y2_stop(session.get());
                send(baseline);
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
                if (data->nativeSpd.isEmpty())
                    worker->setParam(u"running"_s, u"continuous"_s);
                else if (++received == 2)
                {
                    QCOMPARE(data->spd.size(), 161);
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
        for (const auto *label : {"661 samples", "Fidelity Rf", "Gamut Rg", "Local fidelity", "Color vector graphic", "manual", "NORMAL"})
            QVERIFY2(report.contains(label), label);
    }
};

QTEST_GUILESS_MAIN(CaptureReplay)
#include "CaptureReplay.moc"
