#pragma once

#include "SpdData.hpp"
#include "Tm30Report.hpp"

namespace Capture {

QString save(const SpdData &measurement, const QString &documents, const Tm30::Report *report = nullptr);

}
