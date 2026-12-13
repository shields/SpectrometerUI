#pragma once

#include "Tm30.hpp"

struct SpdData;

namespace Tm30 {

enum class Status
{
    Ok,
    NoCoverage,
    NoSignal,
    Underexposed,
    Saturated,
    ExposureUnknown,
    CctOutOfRange,
    NotFinite,
};

struct Report
{
    Status status = Status::NoSignal;
    double cct = 0.0;
    double duv = 0.0;
    double x = 0.0;
    double y = 0.0;
    double u = 0.0;
    double v = 0.0;
    double ra = 0.0;
    double r9 = 0.0;
    Details details;
};

Report report(const SpdData &measurement);
const char *reason(Status status);

}
