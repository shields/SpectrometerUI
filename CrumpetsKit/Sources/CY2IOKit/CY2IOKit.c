// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#include "CY2IOKit.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <TargetConditionals.h>
#include <mach/mach_error.h>
#include <stdio.h>
#include <string.h>

#if TARGET_OS_OSX
#include <IOKit/IOBSD.h>
#include <IOKit/serial/IOSerialKeys.h>
#endif

#define Y2IO_READ_SELECTOR 0
#define Y2IO_WRITE_SELECTOR 1

#ifndef kIOUSBTransactionTimeout
#define kIOUSBTransactionTimeout ((kern_return_t)0xe0004051)
#endif

int32_t y2io_find_driver(uint64_t *entry_id)
{
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("Y2Driver"));
    if (!service)
        return Y2IO_NOT_FOUND;
    kern_return_t result = IORegistryEntryGetRegistryEntryID(service, entry_id);
    IOObjectRelease(service);
    return result;
}

int32_t y2io_open(uint64_t entry_id, uint32_t *connection)
{
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(entry_id));
    if (!service)
        return Y2IO_NOT_FOUND;
    io_connect_t opened = IO_OBJECT_NULL;
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &opened);
    IOObjectRelease(service);
    if (result == KERN_SUCCESS)
        *connection = opened;
    return result;
}

void y2io_close(uint32_t connection)
{
    if (connection)
        IOServiceClose(connection);
}

int32_t y2io_read(uint32_t connection, uint64_t timeout_ms, uint8_t *buffer, size_t *length, int *timed_out)
{
    *timed_out = 0;
    size_t capacity = *length;
    kern_return_t result = IOConnectCallMethod(connection, Y2IO_READ_SELECTOR, &timeout_ms, 1, NULL, 0, NULL, NULL,
                                               buffer, &capacity);
    if (result == kIOReturnTimeout || result == kIOUSBTransactionTimeout)
    {
        *timed_out = 1;
        *length = 0;
        return KERN_SUCCESS;
    }
    if (result == KERN_SUCCESS)
        *length = capacity;
    return result;
}

int32_t y2io_write(uint32_t connection, const uint8_t *bytes, size_t length)
{
    return IOConnectCallStructMethod(connection, Y2IO_WRITE_SELECTOR, bytes, length, NULL, NULL);
}

void y2io_describe(int32_t status, char *buffer, size_t capacity)
{
    snprintf(buffer, capacity, "%s (0x%x)", mach_error_string(status), (unsigned)status);
}

#if TARGET_OS_OSX

static int number_property(io_registry_entry_t entry, CFStringRef key, int *value)
{
    CFTypeRef property = IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key, kCFAllocatorDefault,
                                                         kIORegistryIterateRecursively | kIORegistryIterateParents);
    if (!property)
        return 0;
    int found = CFGetTypeID(property) == CFNumberGetTypeID() && CFNumberGetValue(property, kCFNumberIntType, value);
    CFRelease(property);
    return found;
}

size_t y2io_serial_ports(uint16_t vendor, uint16_t product, char *buffer, size_t capacity)
{
    size_t needed = 0;
    if (capacity)
        buffer[0] = 0;
    io_iterator_t iterator = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue), &iterator)
        != KERN_SUCCESS)
        return 0;
    io_service_t service;
    while ((service = IOIteratorNext(iterator)))
    {
        int vid = 0, pid = 0;
        if (number_property(service, CFSTR("idVendor"), &vid) && number_property(service, CFSTR("idProduct"), &pid)
            && vid == vendor && pid == product)
        {
            CFTypeRef path = IORegistryEntryCreateCFProperty(service, CFSTR(kIOCalloutDeviceKey), kCFAllocatorDefault, 0);
            char text[1024];
            if (path && CFGetTypeID(path) == CFStringGetTypeID()
                && CFStringGetCString(path, text, sizeof(text), kCFStringEncodingUTF8))
            {
                size_t length = strlen(text);
                size_t separator = needed ? 1 : 0;
                if (capacity && needed + separator + length < capacity)
                {
                    if (separator)
                        buffer[needed] = '\n';
                    memcpy(buffer + needed + separator, text, length + 1);
                }
                needed += separator + length;
            }
            if (path)
                CFRelease(path);
        }
        IOObjectRelease(service);
    }
    IOObjectRelease(iterator);
    return needed;
}

#else

size_t y2io_serial_ports(uint16_t vendor, uint16_t product, char *buffer, size_t capacity)
{
    (void)vendor;
    (void)product;
    if (capacity)
        buffer[0] = 0;
    return 0;
}

#endif
