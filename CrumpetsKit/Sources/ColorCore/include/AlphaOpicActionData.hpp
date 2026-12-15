// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include "Core.hpp"

namespace AlphaOpicAction {

struct Weights
{
    double sCone = 0.0;
    double mCone = 0.0;
    double lCone = 0.0;
    double rhodopic = 0.0;
    double melanopic = 0.0;
};

// Element i is the weight at 380 + i nm.
extern const array<Weights, g_limitedVisSize> data;

}
