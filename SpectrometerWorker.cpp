// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-License-Identifier: BSD-3-Clause

#include "SpectrometerWorker.hpp"
#include "SpdData.hpp"

const QString SpectrometerWorker::sDeviceKey = u"Device"_s;
const QString SpectrometerWorker::sDateKey = u"Date"_s;
const QString SpectrometerWorker::sExposureKey = u"Exposure"_s;

SpectrometerWorker::SpectrometerWorker(QObject *parent)
    : QThread(parent)
{
}
SpectrometerWorker::~SpectrometerWorker()
{
}

void SpectrometerWorker::begin()
{
    emit newSpdData(make_shared<SpdData>(), QPrivateSignal());
    start();
}

void SpectrometerWorker::setCurrentDate()
{
    m_date = QDateTime::currentDateTimeUtc();
}
void SpectrometerWorker::emitNewExposureData()
{
    emit newExposureData(m_exposure);
}

void SpectrometerWorker::processSpd(const Data &spd, QByteArray frame, QString status)
{

    auto minNm = m_hintMinNm > 0.0 ? max(m_minNm, m_hintMinNm) : m_minNm;
    auto maxNm = m_hintMaxNm > 0.0 ? min(m_maxNm, m_hintMaxNm) : m_maxNm;
    if (maxNm - minNm < 1)
    {
        minNm = m_minNm;
        maxNm = m_maxNm;
    }

    auto spdData = make_shared<SpdData>();
    spdData->nativeSpd = spd;
    spdData->exposureMs = m_exposure.time;
    const QString mode = frame.isEmpty() ? QString() : m_exposure.ae ? u"automatic"_s : u"manual"_s;
    spdData->setExposure(std::move(frame), mode, std::move(status));

    if (minNm == m_minNm && maxNm == m_maxNm)
    {
        spdData->spd = spd;
    }
    else
    {
        const auto beginIt = ranges::find_if(spd, [minNm](const Entry &entry) {
            return entry.first >= minNm;
        });
        const auto endIt = ranges::find_if(spd | views::reverse, [maxNm](const Entry &entry) {
            return entry.first <= maxNm;
        });

        if (beginIt == ranges::end(spd) || endIt == ranges::rend(spd))
        {
            spdData->spd.clear();
        }
        else
        {
            const auto dropCount = static_cast<ptrdiff_t>(ranges::distance(ranges::begin(spd), beginIt));
            const auto takeCount = static_cast<ptrdiff_t>(ranges::distance(beginIt, endIt.base()));
            spdData->spd = spd | views::drop(dropCount) | views::take(takeCount) | ranges::to<Data>();
            minNm = spdData->spd.front().first;
            maxNm = spdData->spd.back().first;
        }
    }

    spdData->date = m_date;
    spdData->deviceId = m_deviceId;

    spdData->minNm = minNm;
    spdData->maxNm = maxNm;

    static_cast<Analysis &>(*spdData) = analyze(*spdData);

    emit newSpdData(spdData, QPrivateSignal());
}
