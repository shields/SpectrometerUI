#include "Y2Device.hpp"
#include "Transfer.hpp"
#include <QDeadlineTimer>
#include <mach/mach_error.h>

static QString ioError(kern_return_t code)
{
    return QString::fromUtf8(mach_error_string(code)) + u" (0x"_s + QString::number(quint32(code), 16) + u")"_s;
}

Y2Device::~Y2Device()
{
    close();
}

bool Y2Device::open(OpenMode mode)
{
    if (isOpen() || mode != ReadWrite)
        return false;
    const auto service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("Y2Driver"));
    if (!service)
    {
        setErrorString(tr("Connect the Y2 and enable its driver in Settings → General → Drivers."));
        return false;
    }
    const auto result = IOServiceOpen(service, mach_task_self(), 0, &m_connection);
    IOObjectRelease(service);
    if (result != KERN_SUCCESS)
    {
        setErrorString(ioError(result));
        return false;
    }
    return QIODevice::open(mode | Unbuffered);
}

void Y2Device::close()
{
    if (m_connection)
        IOServiceClose(std::exchange(m_connection, IO_OBJECT_NULL));
    m_pending.clear();
    QIODevice::close();
}

qint64 Y2Device::bytesAvailable() const
{
    return m_pending.size() + QIODevice::bytesAvailable();
}

bool Y2Device::waitForReadyRead(int timeout)
{
    if (!m_pending.isEmpty())
        return true;
    QDeadlineTimer deadline(timeout);
    char buffer[y2MaxTransfer];
    while (!deadline.hasExpired())
    {
        size_t length = sizeof(buffer);
        const uint64_t timeoutMs = std::max<qint64>(1, deadline.remainingTime());
        const auto status = IOConnectCallMethod(m_connection, uint32_t(Y2Transfer::Read), &timeoutMs, 1,
                                                nullptr, 0, nullptr, nullptr, buffer, &length);
        if (status != KERN_SUCCESS)
        {
            setErrorString(ioError(status));
            return false;
        }
        if (length)
        {
            m_pending.append(buffer, length);
            return true;
        }
    }
    setErrorString(tr("Timed out waiting for the Y2."));
    return false;
}

qint64 Y2Device::readData(char *output, qint64 capacity)
{
    const qint64 count = std::min<qint64>(capacity, m_pending.size());
    memcpy(output, m_pending.constData(), count);
    m_pending.remove(0, count);
    return count;
}

qint64 Y2Device::writeData(const char *input, qint64 size)
{
    const auto result = IOConnectCallStructMethod(m_connection, uint32_t(Y2Transfer::Write),
                                                   input, size, nullptr, nullptr);
    if (result != KERN_SUCCESS)
    {
        setErrorString(ioError(result));
        return -1;
    }
    return size;
}
