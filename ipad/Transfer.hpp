#pragma once

#include <stdint.h>

enum class Y2Transfer : uint32_t
{
    Read,
    Write
};

constexpr uint32_t y2MaxTransfer = 512;
