// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include <algorithm>
#include <array>
#include <cassert>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <iterator>
#include <limits>
#include <memory>
#include <mutex>
#include <numbers>
#include <numeric>
#include <optional>
#include <ranges>
#include <string>
#include <thread>
#include <tuple>
#include <utility>
#include <variant>
#include <vector>

using namespace std;

constexpr ptrdiff_t g_limitedVisSize = 401; // [380 - 780], 1 nm step

using Entry = pair<double, double>;
using Data = vector<Entry>;
using VisData = vector<double>;

struct XYZ
{
    double X = 0.0;
    double Y = 0.0;
    double Z = 0.0;
};

constexpr bool nearZero(double value)
{
    return abs(value) <= 1e-12;
}
