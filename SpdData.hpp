// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include "Headers.hpp"
#include "Analysis.hpp"

struct SpdData : Measurement, Analysis
{
    QByteArray deviceFrame;
    double exposureMs = 0.0;
    QString exposureMode;
    QString exposureStatus;

    QString deviceId;
    QDateTime date;

    void setExposure(QByteArray frame, QString mode, QString status)
    {
        exposure.fromDevice = !frame.isEmpty();
        exposure.mode = mode == u"automatic"_s ? ExposureMode::Automatic
            : mode == u"manual"_s ? ExposureMode::Manual
            : ExposureMode::Unknown;
        exposure.status = status.isEmpty() ? ExposureStatus::Absent
            : status == u"NORMAL"_s ? ExposureStatus::Normal
            : status == u"UNDER"_s ? ExposureStatus::Under
            : status == u"OVER"_s ? ExposureStatus::Over
            : ExposureStatus::Unknown;
        deviceFrame = std::move(frame);
        exposureMode = std::move(mode);
        exposureStatus = std::move(status);
    }
};
