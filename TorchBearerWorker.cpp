// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-License-Identifier: BSD-3-Clause

#include "TorchBearerWorker.hpp"
#ifdef Q_OS_IOS
# include "ipad/Y2Device.hpp"
#elif !defined(USE_QT_SERIAL_PORT)
# include "TorchBearerDevice.hpp"
#endif

class ReadException : public runtime_error
{
public:
    ReadException(const string &msg)
        : runtime_error("Unable to read from the device: "s + msg)
    {}
};

class ReadTimeout : public ReadException
{
public:
    using ReadException::ReadException;
};

struct TorchBearerWorker::Message
{
    using DeviceID = QString;
    using Exposure = uint32_t;
    using Range = pair<uint16_t, uint16_t>;
    struct Spectrum
    {
        ExposureStatus exposureStatus;
        float exposureTime;
        Data data;
    };

    MessageType type;
    variant<DeviceID, ExposureMode, Exposure, Range, Spectrum> data;
};

QStringList TorchBearerWorker::scanDevices()
{
#ifdef USE_QT_SERIAL_PORT
    return QSerialPortInfo::availablePorts() | views::transform([](const QSerialPortInfo &info) {
        return info.portName();
    }) | ranges::to<QStringList>();
#else
    return QStringList();
#endif
}

TorchBearerWorker::TorchBearerWorker(QObject *parent)
    : SpectrometerWorker(parent)
{
}
TorchBearerWorker::~TorchBearerWorker()
{
    requestClose();
    wait();
}

void TorchBearerWorker::requestClose()
{
    scoped_lock locker(m_mutex);
    m_br = true;
    m_cv.notify_all();
}

bool TorchBearerWorker::setParam(const QString &key, const QVariant &value)
{
    using enum TorchBearerWorker::MessageType;

    bool ok = false;

    if (!isRunning())
    {
        if (key == u"device"_sv)
        {
            m_dev = value.toString();
            return true;
        }
        else if (key == u"openerr"_sv)
        {
            m_openError = value.toBool();
            return true;
        }
        else if (key == u"autoexposure"_sv)
        {
            m_automaticExposureAtStart = value.toBool();
            return true;
        }
        else if (key == u"min"_sv)
        {
            m_hintMinNm = value.toDouble();
            return true;
        }
        else if (key == u"max"_sv)
        {
            m_hintMaxNm = value.toDouble();
            return true;
        }
    }

    scoped_lock locker(m_mutex);

    if (key == u"running"_sv)
    {
        const auto valueStr = value.isNull() ? QString() : value.toString();
        const bool isContinuous = (valueStr == u"continuous"_s);
        const bool isSingle = (valueStr == u"single"_s);
        if (isContinuous || isSingle)
        {
            m_commands.emplace_back(GET_DATA, QByteArray());
            m_singleMeasurementAttempts = isSingle ? 2 : 0;

            // Sometimes we obtain spectrum from previous measurement, so measure twice
            m_ignoreDataForSingleMeasurement = isSingle;
        }
        else
        {
            m_commands.emplace_back(STOP, QByteArray());
            m_singleMeasurementAttempts = 0;
        }
        ok = true;
    }

    if (key == u"exposure"_sv)
    {
        if (value.isNull())
        {
            // Prevent device hang
            if (m_exposure.time < m_minAllowedAutoExposure)
            {
                m_commands.emplace_back(SET_EXPOSURE, intToBa(static_cast<int>(m_minAllowedAutoExposure * 1e3)));
                m_commands.emplace_back(GET_EXPOSURE, QByteArray());
            }
            else if (m_exposure.time > m_maxAllowedAutoExposure)
            {
                m_commands.emplace_back(SET_EXPOSURE, intToBa(static_cast<int>(m_maxAllowedAutoExposure * 1e3)));
                m_commands.emplace_back(GET_EXPOSURE, QByteArray());
            }

            m_commands.emplace_back(SET_EXPOSURE_MODE, intToBa(ExposureMode::AUTOMATIC));
            m_commands.emplace_back(GET_EXPOSURE_MODE, QByteArray());

            ok = true;
        }
        else if (const auto exposureTime = value.toDouble(); exposureTime > 0.0)
        {
            m_commands.emplace_back(SET_EXPOSURE_MODE, intToBa(ExposureMode::MANUAL));
            m_commands.emplace_back(GET_EXPOSURE_MODE, QByteArray());
            m_commands.emplace_back(SET_EXPOSURE, intToBa(static_cast<int>(exposureTime * 1e3)));
            m_commands.emplace_back(GET_EXPOSURE, QByteArray());

            ok = true;
        }
    }

    m_mustEmitCommandsFinished = true;
    if (Q_UNLIKELY(!ok))
    {
        processCommandsFinished();
    }

    m_cv.notify_all();

    return ok;
}

QString TorchBearerWorker::staticDataName() const
{
    return QString();
}

void TorchBearerWorker::run()
{
    using enum TorchBearerWorker::MessageType;

    QString errStr;

    auto selfDestroy = qScopeGuard([this, &errStr] {
        processCommandsFinished();
        if (!errStr.isEmpty())
        {
            qCritical().noquote() << errStr;
            if (m_openError)
            {
                emit errorMesssage(errStr);
            }
        }
        deleteLater();
    });

#ifdef USE_QT_SERIAL_PORT
    if (m_dev.isEmpty())
    {
        m_dev = scanDevices().value(0);
    }
    QSerialPort device(m_dev);
    device.setBaudRate(115200);
#elif defined(Q_OS_IOS)
    Y2Device device;
#else
    TorchBearerDevice device;
#endif

    if (!device.open(QIODevice::ReadWrite))
    {
        errStr = tr("Unable to open device: %1").arg(device.errorString());
        return;
    }

    bool working = false;

    m_openError = true;

    try
    {
        if (!synchronize(device))
        {
            return;
        }
        if (m_deviceId.isEmpty())
        {
            throw runtime_error("Unable to get the device ID");
        }

#if defined(Q_OS_IOS) || defined(Y2_NATIVE_UI)
        if (!m_deviceId.startsWith(u"Y2"_sv))
        {
            throw runtime_error("The connected serial device did not identify as a Y2 spectrometer");
        }
#endif
        xferMessage(device, GET_RANGE);
        if (m_minNm <= 0.0 || m_maxNm < m_minNm)
        {
            throw runtime_error("Unable to get the device range");
        }

        m_exposure.min = 0.1;
        m_exposure.max = 5000.0;

        xferMessage(device, GET_EXPOSURE);
        if (m_exposure.time < 0.0)
        {
            throw runtime_error("Unable to get exposure time");
        }

        xferMessage(device, GET_EXPOSURE_MODE);
        if (!m_exposureMode.has_value())
        {
            throw runtime_error("Unable to get exposure mode");
        }

        if (m_automaticExposureAtStart)
        {
            enableAutomaticExposure(device);
        }

        processSpd(Data());

        int singleMeasurementAttempts = 0;

        for (;;)
        {
            Commands commands;

            {
                unique_lock locker(m_mutex);

                while (!m_br && !working && m_commands.empty() && m_cv.wait_for(locker, 1.5s) == cv_status::timeout)
                {
                    // Ping the device to check if it's still alive
                    locker.unlock();
                    xferMessage(device, GET_EXPOSURE_MODE);
                    locker.lock();
                }

                if (m_br)
                {
                    break;
                }

                commands = std::move(m_commands);

                if (m_singleMeasurementAttempts > 0)
                {
                    singleMeasurementAttempts = m_singleMeasurementAttempts;
                    m_singleMeasurementAttempts = 0;
                }
                else if (singleMeasurementAttempts > 0 && working && (!m_exposure.aeInProgress || (m_exposure.ae && qFuzzyCompare(m_exposure.time, m_maxAllowedAutoExposure))))
                {
                    if (m_ignoreDataForSingleMeasurement)
                    {
                        m_ignoreDataForSingleMeasurement = false;
                    }
                    else if (m_exposure.aeInProgress && singleMeasurementAttempts > 1)
                    {
                        singleMeasurementAttempts -= 1;
                    }
                    else
                    {
                        commands.emplace_back(STOP, QByteArray());
                        singleMeasurementAttempts = 0;
                    }
                }
            }

            if (!commands.empty())
            {
                bool restoreWorking = working;

                if (working)
                {
                    working = false;
                    stopStreaming(device, StopReason::Command);
                }

                for (auto &&[messageType, messageValue] : as_const(commands))
                {
                    if (messageType == STOP)
                    {
                        restoreWorking = false;
                        continue;
                    }

                    if (messageType == GET_DATA)
                    {
                        restoreWorking = true;
                        continue;
                    }

                    xferMessage(device, messageType, messageValue);
                }

                if (singleMeasurementAttempts <= 0)
                {
                    processCommandsFinished();
                }

                if (restoreWorking)
                {
                    xferMessage(device, GET_DATA);
                    working = true;
                }
            }

            if (working)
            {
                readData(device);
            }
        }
    }
    catch (const ReadException &e)
    {
        errStr = QString::fromUtf8(e.what());
    }
    catch (const runtime_error &e)
    {
        errStr = QString::fromUtf8(e.what());
        return;
    }

    if (working)
    {
        try
        {
            stopStreaming(device, StopReason::Close);
        }
        catch (const exception &e)
        {
            if (errStr.isEmpty())
            {
                errStr = QString::fromUtf8(e.what());
            }
        }
    }
}

bool TorchBearerWorker::synchronize(QIODevice &device)
{
    using enum TorchBearerWorker::MessageType;

    // A Y2 pauses for at least 200 ms between spectra, so a line that never pauses is not a Y2 that a STOP can settle.
    constexpr int lineGapMs = 30;
    constexpr int maxLineBusyMs = 2000;

    QElapsedTimer busy;
    busy.start();
    while (device.bytesAvailable() > 0 || device.waitForReadyRead(lineGapMs))
    {
        device.readAll();
        if (busy.hasExpired(maxLineBusyMs))
        {
            throw runtime_error("The device sends data without pausing, which a Y2 spectrometer does not do");
        }
    }
    m_received.clear();

    if (!stopStreaming(device, StopReason::Startup))
    {
        return false;
    }

    // Without the length byte the Y2 overruns a buffer and corrupts its wavelength range until it is power cycled.
    xferMessage(device, GET_DEVICE_ID, intToBa(static_cast<uint8_t>(0x18)));
    return true;
}

void TorchBearerWorker::enableAutomaticExposure(QIODevice &device)
{
    using enum TorchBearerWorker::MessageType;

    // Automatic exposure that starts from an exposure time outside these bounds can hang the Y2.
    const double start = clamp(m_exposure.time, m_minAllowedAutoExposure, m_maxAllowedAutoExposure);
    const bool moves = start != m_exposure.time;
    if (moves)
    {
        xferMessage(device, SET_EXPOSURE, intToBa(static_cast<int>(start * 1e3)));
        xferMessage(device, GET_EXPOSURE);
        if (m_exposure.time < m_minAllowedAutoExposure || m_exposure.time > m_maxAllowedAutoExposure)
        {
            throw runtime_error("The Y2 did not accept an exposure time that automatic exposure can start from");
        }
    }
    // The mode read before a SET_EXPOSURE says nothing about the mode after it.
    if (moves || m_exposureMode != ExposureMode::AUTOMATIC)
    {
        xferMessage(device, SET_EXPOSURE_MODE, intToBa(ExposureMode::AUTOMATIC));
        xferMessage(device, GET_EXPOSURE_MODE);
        if (m_exposureMode != ExposureMode::AUTOMATIC)
        {
            throw runtime_error("The Y2 did not switch to automatic exposure");
        }
    }
}

bool TorchBearerWorker::stopStreaming(QIODevice &device, StopReason reason)
{
    using enum TorchBearerWorker::MessageType;

    // A Y2 left streaming by a session that never sent STOP keeps sending spectra. It usually acknowledges STOP with
    // its next spectrum, labelled STOP, but sometimes stops silently, and it ignores queries while a STOP is pending.
    // An idle Y2 ignores STOP. A command that reaches the Y2 while it is sending a spectrum, or a command with a payload,
    // such as GET_DEVICE_ID, that reaches it while it is streaming, can desynchronize its command parser until it is
    // power cycled, so commands go out only on a quiet line or right after a complete frame.
    constexpr int longestFrameIntervalMs = 6500;
    constexpr int frameOverheadMs = 600;
    constexpr int maxFramesAfterStop = 3;
    constexpr int maxClosingMs = 10000;
    const bool startup = reason == StopReason::Startup;
    const bool closing = reason == StopReason::Close;
    const int firstWaitMs = m_exposure.time > 0.0
        ? min(longestFrameIntervalMs, static_cast<int>(m_exposure.time) + frameOverheadMs)
        : longestFrameIntervalMs;
    // A first wait sized by the last exposure can end while auto exposure lengthens the pending one and the Y2 still
    // ignores queries, so it earns another query.
    const int maxSilentIntervals = firstWaitMs < longestFrameIntervalMs ? 2 : 1;
    QElapsedTimer stopping;
    stopping.start();

    auto stop = [&] {
        writeMessage(device, STOP);
        if (!closing)
        {
            writeMessage(device, GET_RANGE);
        }
    };
    m_damagedFrames = 0;
    stop();

    bool retried = false;
    int framesAfterStop = 0;
    auto stopAgain = [&] {
        if (retried)
        {
            throw runtime_error("The device keeps sending spectra and does not respond to commands. Unplug it and connect it again.");
        }
        retried = true;
        framesAfterStop = 0;
        stop();
    };
    auto countFrame = [&] {
        if (++framesAfterStop > maxFramesAfterStop)
        {
            stopAgain();
            return false;
        }
        return true;
    };

    // A prompt reply does not prove the Y2 has stopped, so wait one frame interval for a spectrum before trusting it.
    auto frameDuringInterval = [&]() -> optional<MessageType> {
        writeMessage(device, GET_EXPOSURE);
        QElapsedTimer waited;
        waited.start();
        qint64 intervalMs = longestFrameIntervalMs;
        for (;;)
        {
            const auto remainingMs = intervalMs - waited.elapsed();
            if (remainingMs <= 0)
            {
                return nullopt;
            }
            QByteArray frame;
            try
            {
                frame = readFrame(device, static_cast<int>(remainingMs));
            }
            catch (const ReadTimeout &)
            {
                m_received.clear();
                return nullopt;
            }
            const auto type = static_cast<MessageType>(frame[5]);
            if (type != GET_EXPOSURE || frame.size() != 13)
            {
                return type;
            }
            const auto exposureMs = qFromLittleEndian<uint32_t>(frame.constData() + 6) / 1000;
            intervalMs = min<qint64>(longestFrameIntervalMs, exposureMs + frameOverheadMs);
        }
    };

    int silentIntervals = 0;
    for (;;)
    {
        if (startup)
        {
            scoped_lock locker(m_mutex);
            if (m_br)
            {
                return false;
            }
        }
        qint64 waitMs = silentIntervals == 0 ? firstWaitMs : longestFrameIntervalMs;
        if (closing)
        {
            const auto remainingMs = maxClosingMs - stopping.elapsed();
            if (remainingMs <= 0)
            {
                throw ReadException("The device did not stop");
            }
            waitMs = min(waitMs, remainingMs);
        }
        QByteArray frame;
        int damaged = 0;
        try
        {
            frame = readFrame(device, static_cast<int>(waitMs), &damaged);
        }
        catch (const ReadTimeout &)
        {
            m_received.clear();
            if (closing)
            {
                if (stopping.hasExpired(maxClosingMs))
                {
                    throw ReadException("The device did not stop");
                }
                // No command follows a closing STOP, so a quiet frame interval is enough.
                break;
            }
            if (++silentIntervals > maxSilentIntervals)
            {
                throw ReadException("The device does not respond");
            }
            writeMessage(device, GET_RANGE);
            continue;
        }
        silentIntervals = 0;
        const auto type = static_cast<MessageType>(frame[5]);
        if (type == GET_RANGE && frame.size() == 13 && damaged == 0)
        {
            const auto interruption = frameDuringInterval();
            if (!interruption)
            {
                break;
            }
            if (*interruption != STOP)
            {
                stopAgain();
            }
            else if (!startup)
            {
                break;
            }
            else if (countFrame())
            {
                writeMessage(device, GET_RANGE);
            }
        }
        else if (type == STOP && !startup)
        {
            // Only the session's own STOP is pending, so its acknowledgement settles the Y2.
            break;
        }
        else if (countFrame() && type == STOP)
        {
            writeMessage(device, GET_RANGE);
        }
    }

    if (m_exposure.aeInProgress)
    {
        m_exposure.aeInProgress = false;
        emitNewExposureData();
    }
    return true;
}

void TorchBearerWorker::writeMessage(QIODevice &device, MessageType messageType, const QByteArrayView data)
{
    const auto messageData = buildMessage(messageType, data);
    if (device.write(messageData) < messageData.size() || !device.waitForBytesWritten(1000))
    {
        throw runtime_error("Unable to write to the device: " + device.errorString().toStdString());
    }
}

void TorchBearerWorker::xferMessage(QIODevice &device, MessageType messageType, const QByteArrayView data)
{
    writeMessage(device, messageType, data);
    if (messageType != MessageType::GET_DATA)
    {
        constexpr int maxUnrelatedMessages = 64;
        constexpr int maxReplyWaitMs = 7500;
        QElapsedTimer waited;
        waited.start();
        for (int unrelated = 0; readData(device) != messageType; ++unrelated)
        {
            if (unrelated == maxUnrelatedMessages || waited.hasExpired(maxReplyWaitMs))
            {
                throw ReadException("No response to the command");
            }
        }
    }
}

void TorchBearerWorker::processCommandsFinished()
{
    if (m_mustEmitCommandsFinished)
    {
        m_mustEmitCommandsFinished = false;
        emit commandsFinished();
    }
}

uint8_t TorchBearerWorker::calculateChecksum(const QByteArrayView message)
{
    uint8_t sum = 0;
    for (const auto byte : message)
        sum += uint8_t(byte);
    return sum;
}
QByteArray TorchBearerWorker::buildMessage(MessageType messageType, const QByteArrayView data)
{
    QByteArray message;
    message.reserve(2 + 3 + 1 + data.size() + 1 + 2);
    auto append_value = [&](auto value, qsizetype len) {
        message.append(reinterpret_cast<const char *>(&value), min<qsizetype>(len, sizeof(value)));
    };
    message += "\xCC\x01";
    append_value(9 + data.size(), 3);
    append_value(static_cast<int>(messageType), 1);
    message += data;
    append_value(calculateChecksum(message), 1);
    message += "\r\n";
    return message;
}
QByteArray TorchBearerWorker::intToBa(auto val)
{
    return QByteArray(reinterpret_cast<const char *>(&val), sizeof(val));
}

optional<TorchBearerWorker::Message> TorchBearerWorker::parseMessage(MessageType messageType, const QByteArrayView data) const
{
    optional<TorchBearerWorker::Message> message;
    auto getMessageData = [&]()->decltype(Message::data)& {
        message.emplace().type = messageType;
        return message->data;
    };
    switch (messageType)
    {
        using enum TorchBearerWorker::MessageType;
        case GET_DEVICE_ID:
            if (!data.empty())
            {
                getMessageData() = QString::fromLatin1(data);
            }
            break;
        case GET_EXPOSURE_MODE:
            if (data.size() == sizeof(ExposureMode))
            {
                getMessageData() = static_cast<ExposureMode>(data[0]);
            }
            break;
        case GET_EXPOSURE:
            if (data.size() == sizeof(Message::Exposure))
            {
                getMessageData() = qFromLittleEndian<Message::Exposure>(data.data());
            }
            break;
        case GET_RANGE:
            if (data.size() == sizeof(uint16_t) * 2)
            {
                getMessageData() = Message::Range {
                    qFromLittleEndian<uint16_t>(data.data()),
                    qFromLittleEndian<uint16_t>(data.data() + 2),
                };
            }
            break;
        case GET_DATA:
            if (constexpr qsizetype spectrumInfoSize = 19; data.size() > spectrumInfoSize && (data.size() - spectrumInfoSize) % sizeof(uint16_t) == 0)
            {
                const qsizetype count = (data.size() - spectrumInfoSize) / 2;
                if (count != m_maxNm - m_minNm + 1)
                {
                    throw ReadException("Spectrum length differs from the reported wavelength range");
                }
                auto &spectrum = getMessageData().emplace<Message::Spectrum>(Message::Spectrum {
                    .exposureStatus = static_cast<ExposureStatus>(data[0]),
                    .exposureTime = qFromLittleEndian<uint32_t>(data.data() + 1) / 1000.0f
                });
                const auto encodedExponent = qFromBigEndian<uint16_t>(data.data() + 5);
                const auto sn = qFromLittleEndian<uint32_t>(data.data() + 7);
                const auto exInfo = qFromLittleEndian<uint64_t>(data.data() + 11);
                const auto exposureTimeData = bit_cast<uint32_t>(spectrum.exposureTime);
                const uint32_t common = qbswap(exposureTimeData) ^ static_cast<uint32_t>(exInfo >> 16);
                const uint16_t keyA = (common ^ (exposureTimeData ^ sn) >> 16 ^ sn ^ exInfo) & 0xFFFF;
                const uint16_t keyB = ((common >> 16) ^ exposureTimeData ^ sn) & 0xFFFF;
                const uint16_t exponent = encodedExponent ^ 8848;
                const auto scale = pow(10.0f, static_cast<float>(exponent));
                spectrum.data.reserve(count);
                for (qsizetype i = 0; i < count; ++i)
                {
                    const auto encoded = qFromLittleEndian<uint16_t>(data.data() + spectrumInfoSize + 2 * i);
                    spectrum.data.emplaceBack(m_minNm + i, (encoded ^ (i < count / 2 ? keyA : keyB)) / scale);
                }
            }
            break;
        case STOP:
        case SET_EXPOSURE_MODE:
        case SET_EXPOSURE:
            getMessageData();
            break;
        default:
            qDebug() << "Unknown message type:" << messageType << data.size() << "bytes";
            break;
    }
    return message;
}

QByteArray TorchBearerWorker::readFrame(QIODevice &device, int timeoutMs, int *damaged)
{
    constexpr qsizetype maxFrameLength = 19 + 9 + 2 * 65536;
    // A false header inside a damaged frame must not hold back the valid frames behind it.
    const qsizetype maxResyncLength = m_minNm > 0.0 && m_maxNm >= m_minNm
        ? 19 + 9 + 2 * static_cast<qsizetype>(m_maxNm - m_minNm + 1)
        : maxFrameLength;

    auto fill = [&](qsizetype size) {
        while (m_received.size() < size)
        {
            if (device.bytesAvailable() == 0 && !device.waitForReadyRead(timeoutMs))
            {
                throw ReadTimeout("Timeout: "s + device.errorString().toStdString());
            }
            const auto bytes = device.readAll();
            if (bytes.isEmpty())
            {
                throw ReadException("Empty read");
            }
            m_received += bytes;
        }
    };
    int damagedFrames = 0;
    bool resyncing = false;
    qsizetype discarded = 0;
    auto discard = [&](qsizetype count) {
        m_received.remove(0, count);
        discarded += count;
        if (discarded > maxFrameLength)
        {
            throw ReadException("The device sends data that is not a valid message");
        }
    };
    auto discardCandidate = [&] {
        ++damagedFrames;
        resyncing = true;
        discard(1);
    };
    for (;;)
    {
        fill(6);
        if (!m_received.startsWith("\xCC\x81"))
        {
            if (!resyncing)
            {
                ++damagedFrames;
                resyncing = true;
            }
            const auto header = m_received.indexOf("\xCC\x81", 1);
            discard(header >= 0 ? header : m_received.size() - (m_received.endsWith('\xCC') ? 1 : 0));
            continue;
        }
        const auto *header = reinterpret_cast<const uint8_t *>(m_received.constData());
        const qsizetype length = header[2] | (header[3] << 8) | (header[4] << 16);
        if (length < 9 || length > (resyncing ? maxResyncLength : maxFrameLength))
        {
            discardCandidate();
            continue;
        }
        fill(length);
        const auto frame = m_received.first(length);
        if (!frame.endsWith("\r\n") || calculateChecksum(QByteArrayView(frame).first(length - 3)) != static_cast<uint8_t>(frame[length - 3]))
        {
            discardCandidate();
            continue;
        }
        m_received.remove(0, length);
        if (damaged)
        {
            *damaged = damagedFrames;
        }
        return frame;
    }
}

TorchBearerWorker::MessageType TorchBearerWorker::readData(QIODevice &device)
{
    // A Y2 occasionally loses bytes from a spectrum on its way to the host, so a damaged frame is dropped unless the
    // damage persists.
    constexpr int maxDamagedFrames = 3;
    int damaged = 0;
    const auto frame = readFrame(device, 7500, &damaged);
    if (damaged > 0)
    {
        qWarning() << "Dropped" << damaged << "damaged frames from the device";
    }
    m_damagedFrames = damaged > 0 ? m_damagedFrames + damaged : 0;
    if (m_damagedFrames >= maxDamagedFrames)
    {
        throw ReadException("Invalid message checksum or footer");
    }
    const auto type = static_cast<MessageType>(frame[5]);
    const auto message = parseMessage(type, QByteArrayView(frame).sliced(6, frame.size() - 9));
    if (!message)
    {
        throw ReadException("Unexpected response type or payload length");
    }
    using enum TorchBearerWorker::MessageType;
    switch (message->type)
    {
        case STOP:
        {
            if (m_exposure.aeInProgress)
            {
                m_exposure.aeInProgress = false;
                emitNewExposureData();
            }
            break;
        }
        case GET_DEVICE_ID:
        {
            m_deviceId = get<Message::DeviceID>(message->data);
            break;
        }
        case GET_RANGE:
        {
            const auto [minNm, maxNm] = get<Message::Range>(message->data);
            m_minNm = minNm;
            m_maxNm = maxNm;
            break;
        }
        case GET_EXPOSURE_MODE:
        {
            m_exposureMode = get<ExposureMode>(message->data);
            m_exposure.ae = (m_exposureMode.value() == ExposureMode::AUTOMATIC);
            if (!m_exposure.ae)
            {
                m_exposure.aeInProgress = false;
            }
            emitNewExposureData();
            break;
        }
        case GET_EXPOSURE:
        {
            {
                scoped_lock locker(m_mutex);
                m_exposure.time = get<Message::Exposure>(message->data) / 1e3;
            }
            emitNewExposureData();
            break;
        }
        case GET_DATA:
        {
            if (!m_ignoreDataForSingleMeasurement)
            {
                const auto &spectrum = get<Message::Spectrum>(message->data);
                m_exposure.aeInProgress = (spectrum.exposureStatus != ExposureStatus::NORMAL);
                {
                    scoped_lock locker(m_mutex);
                    m_exposure.time = spectrum.exposureTime;
                }
                setCurrentDate();
                emitNewExposureData();
                const auto status = QMetaEnum::fromType<ExposureStatus>().valueToKey(int(spectrum.exposureStatus));
                processSpd(spectrum.data, frame, status ? QString::fromLatin1(status) : u"unknown"_s);
            }
            break;
        }
        default:
        {
            break;
        }
    }
    return type;
}
