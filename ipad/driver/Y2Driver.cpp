// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#include "Y2Driver.h"
#include "Y2Client.h"
#include <DriverKit/IOLib.h>

struct Y2Driver_IVars
{
    bool claimed;
};

bool Y2Driver::init()
{
    if (!super::init())
        return false;
    ivars = IONewZero(Y2Driver_IVars, 1);
    return ivars != nullptr;
}

void Y2Driver::free()
{
    IOSafeDeleteNULL(ivars, Y2Driver_IVars, 1);
    super::free();
}

kern_return_t Y2Driver::Start_Impl(IOService *provider)
{
    auto result = Start(provider, SUPERDISPATCH);
    if (result == kIOReturnSuccess)
        result = SetName("Y2Driver");
    if (result == kIOReturnSuccess)
        result = RegisterService();
    return result;
}

IOService *Y2Driver::claimInterface()
{
    if (__atomic_test_and_set(&ivars->claimed, __ATOMIC_ACQUIRE))
        return nullptr;
    auto *provider = GetProvider();
    if (!provider)
        releaseInterface();
    return provider;
}

void Y2Driver::releaseInterface()
{
    __atomic_clear(&ivars->claimed, __ATOMIC_RELEASE);
}

kern_return_t Y2Driver::NewUserClient_Impl(uint32_t type, IOUserClient **client)
{
    if (type != 0)
        return kIOReturnUnsupported;
    IOService *service = nullptr;
    const auto result = Create(this, "UserClientProperties", &service);
    if (result != kIOReturnSuccess)
        return result;
    *client = OSDynamicCast(Y2Client, service);
    if (!*client)
    {
        service->release();
        return kIOReturnBadArgument;
    }
    return kIOReturnSuccess;
}
