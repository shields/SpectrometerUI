#pragma once

#include "../Headers.hpp"
#include <IOKit/IOKitLib.h>

class Y2Device final : public QIODevice
{
public:
    ~Y2Device() override;
    bool open(OpenMode mode) override;
    void close() override;
    bool isSequential() const override { return true; }
    qint64 bytesAvailable() const override;
    bool waitForReadyRead(int timeout) override;
    bool waitForBytesWritten(int) override { return true; }

protected:
    qint64 readData(char *output, qint64 capacity) override;
    qint64 writeData(const char *input, qint64 size) override;

private:
    io_connect_t m_connection = IO_OBJECT_NULL;
    QByteArray m_pending;
};
