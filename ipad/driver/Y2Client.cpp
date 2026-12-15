// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#include "Y2Client.h"
#include "Y2Driver.h"
#include "../Transfer.hpp"
#include <DriverKit/IOBufferMemoryDescriptor.h>
#include <DriverKit/IOLib.h>
#include <DriverKit/OSData.h>
#include <USBDriverKit/IOUSBHostInterface.h>
#include <USBDriverKit/IOUSBHostPipe.h>

struct Y2Client_IVars
{
    Y2Driver *driver;
    IOUSBHostInterface *interface;
    IOUSBHostPipe *input;
    IOUSBHostPipe *output;
    IOBufferMemoryDescriptor *buffer;
    IOAddressSegment memory;
    uint32_t packetSize;
};

static kern_return_t findPipes(Y2Client_IVars &port)
{
    for (uint8_t number = 1; number <= 15; ++number)
    {
        for (unsigned direction = 0; direction <= 1; ++direction)
        {
            auto &pipe = direction ? port.input : port.output;
            if (pipe)
                continue;
            IOUSBHostPipe *candidate = nullptr;
            if (port.interface->CopyPipe(number | (direction << 7), &candidate) != kIOReturnSuccess)
                continue;
            IOUSBStandardEndpointDescriptors descriptors{};
            const auto result = candidate->GetDescriptors(&descriptors, kIOUSBGetEndpointDescriptorOriginal);
            if (result != kIOReturnSuccess || (descriptors.descriptor.bmAttributes & 3) != 2)
            {
                candidate->release();
                if (result != kIOReturnSuccess)
                    return result;
                continue;
            }
            pipe = candidate;
            if (direction)
                port.packetSize = descriptors.descriptor.wMaxPacketSize & 0x7ff;
        }
        if (port.input && port.output)
            return port.packetSize && port.packetSize <= y2MaxTransfer ? kIOReturnSuccess : kIOReturnUnsupported;
    }
    return kIOReturnNotFound;
}

static kern_return_t configureUart(Y2Client_IVars &port)
{
    uint16_t transferred = 0;
    auto result = port.interface->DeviceRequest(0xc0, 0x5f, 0, 0, 2, port.buffer, &transferred, 1000);
    if (result != kIOReturnSuccess || transferred != 2)
        return result == kIOReturnSuccess ? kIOReturnUnderrun : result;
    const auto version = *reinterpret_cast<const uint8_t *>(port.memory.address);
    struct Request { uint8_t command; uint16_t value; uint16_t index; };
    const Request setup[] = {
        {0xa1, 0, 0},
        {0x9a, 0x1312, uint16_t(version > 0x27 ? 0xf386 : 0xf306)},
        {0x9a, uint16_t(version >= 0x30 ? 0x2518 : 0x1818), 0xc3},
        {0x9a, 0x2727, 0}
    };
    for (const auto &r : setup)
    {
        result = port.interface->DeviceRequest(0x40, r.command, r.value, r.index, 0, nullptr, &transferred, 1000);
        if (result != kIOReturnSuccess)
            break;
    }
    return result;
}

bool Y2Client::init()
{
    if (!super::init())
        return false;
    ivars = IONewZero(Y2Client_IVars, 1);
    return ivars != nullptr;
}

void Y2Client::free()
{
    IOSafeDeleteNULL(ivars, Y2Client_IVars, 1);
    super::free();
}

kern_return_t Y2Client::Start_Impl(IOService *provider)
{
    auto result = Start(provider, SUPERDISPATCH);
    if (result != kIOReturnSuccess)
        return result;
    auto *driver = OSDynamicCast(Y2Driver, provider);
    if (!driver)
        return kIOReturnNoDevice;
    auto *providerUSB = driver->claimInterface();
    if (!providerUSB)
        return kIOReturnExclusiveAccess;
    auto *usb = OSDynamicCast(IOUSBHostInterface, providerUSB);
    if (!usb)
    {
        driver->releaseInterface();
        return kIOReturnNoDevice;
    }
    result = usb->Open(driver, 0, nullptr);
    if (result != kIOReturnSuccess)
    {
        driver->releaseInterface();
        return result;
    }
    driver->retain();
    ivars->driver = driver;
    usb->retain();
    ivars->interface = usb;
    result = findPipes(*ivars);
    if (result == kIOReturnSuccess)
        result = usb->CreateIOBuffer(kIOMemoryDirectionInOut, y2MaxTransfer, &ivars->buffer);
    if (result == kIOReturnSuccess)
        result = ivars->buffer->SetLength(y2MaxTransfer);
    if (result == kIOReturnSuccess)
        result = ivars->buffer->GetAddressRange(&ivars->memory);
    if (result == kIOReturnSuccess)
        result = configureUart(*ivars);
    if (result != kIOReturnSuccess)
        closePort();
    return result;
}

void Y2Client::closePort()
{
    OSSafeReleaseNULL(ivars->buffer);
    OSSafeReleaseNULL(ivars->input);
    OSSafeReleaseNULL(ivars->output);
    if (ivars->interface)
    {
        ivars->interface->Close(ivars->driver, 0);
        OSSafeReleaseNULL(ivars->interface);
        ivars->driver->releaseInterface();
        OSSafeReleaseNULL(ivars->driver);
    }
}

kern_return_t Y2Client::Stop_Impl(IOService *provider)
{
    closePort();
    return Stop(provider, SUPERDISPATCH);
}

kern_return_t Y2Client::ExternalMethod(uint64_t selector, IOUserClientMethodArguments *args,
                                       const IOUserClientMethodDispatch *, OSObject *, void *)
{
    if (!ivars->interface)
        return kIOReturnOffline;
    if (!args || args->structureInputDescriptor || args->structureOutputDescriptor || args->completion)
        return kIOReturnBadArgument;
    auto *bytes = reinterpret_cast<uint8_t *>(ivars->memory.address);
    uint32_t transferred = 0;
    if (selector == uint32_t(Y2Transfer::Write))
    {
        if (!args->structureInput || args->scalarInputCount)
            return kIOReturnBadArgument;
        const auto size = args->structureInput->getLength();
        if (size == 0 || size > y2MaxTransfer)
            return kIOReturnBadArgument;
        memcpy(bytes, args->structureInput->getBytesNoCopy(), size);
        const auto result = ivars->output->IO(ivars->buffer, static_cast<uint32_t>(size), &transferred, 1000);
        if (result == kIOReturnSuccess && transferred != size)
            return kIOReturnUnderrun;
        return result;
    }
    if (selector != uint32_t(Y2Transfer::Read))
        return kIOReturnUnsupported;
    if (args->scalarInputCount != 1 || args->structureInput || args->structureOutputMaximumSize < ivars->packetSize)
        return kIOReturnBadArgument;
    const auto timeout = args->scalarInput[0];
    if (timeout == 0 || timeout > 7500)
        return kIOReturnBadArgument;
    const auto result = ivars->input->IO(ivars->buffer, ivars->packetSize, &transferred, static_cast<uint32_t>(timeout));
    if (result != kIOReturnSuccess)
        return result;
    args->structureOutput = OSData::withBytes(bytes, transferred);
    return args->structureOutput ? kIOReturnSuccess : kIOReturnNoMemory;
}
