// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include <stdint.h>

enum class Y2Transfer : uint32_t
{
    Read,
    Write
};

constexpr uint32_t y2MaxTransfer = 512;
