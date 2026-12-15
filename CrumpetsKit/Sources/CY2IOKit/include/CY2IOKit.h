// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#ifndef CY2IOKit_h
#define CY2IOKit_h

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The largest transfer the Y2Driver user client accepts, and the largest read it returns.
#define Y2IO_MAX_TRANSFER 512
/// The longest read timeout, in milliseconds, the Y2Driver user client accepts.
#define Y2IO_MAX_READ_TIMEOUT_MS 7500

/// Status codes are kern_return_t values; 0 is success.
#define Y2IO_NOT_FOUND 1

/// Writes the IOKit registry entry ID of the Y2Driver service to `entry_id`. Returns Y2IO_NOT_FOUND when
/// the driver is not present.
int32_t y2io_find_driver(uint64_t *entry_id);

/// Opens a user client on the service with that registry entry ID.
int32_t y2io_open(uint64_t entry_id, uint32_t *connection);

void y2io_close(uint32_t connection);

/// Waits up to `timeout_ms` for bytes from the device. On success `*length` is the byte count, which is zero
/// when nothing arrived; `*timed_out` is set when the driver reported a timeout.
int32_t y2io_read(uint32_t connection, uint64_t timeout_ms, uint8_t *buffer, size_t *length, int *timed_out);

int32_t y2io_write(uint32_t connection, const uint8_t *bytes, size_t length);

/// Copies a description of the status into `buffer` as a NUL-terminated string.
void y2io_describe(int32_t status, char *buffer, size_t capacity);

/// Whether the driver is turned on in Settings, as y2io_driver_setting reports it.
#define Y2IO_DRIVER_SETTING_UNKNOWN 0
#define Y2IO_DRIVER_SETTING_ON 1
#define Y2IO_DRIVER_SETTING_OFF 2

/// iPadOS 27 or later: asks the system whether the driver with `driver_bundle_id`, embedded in the app with
/// `app_bundle_id`, is turned on in Settings. Returns Y2IO_DRIVER_SETTING_UNKNOWN on earlier systems, where Apple
/// calls the query unreliable, on other platforms, and when the query fails. A failure's description is copied
/// into `failure`, which is otherwise left empty; an error from the system gets the same description each time it
/// repeats. The call waits for the system's answer.
int32_t y2io_driver_setting(const char *app_bundle_id, const char *driver_bundle_id, char *failure, size_t capacity);

/// macOS only: writes the callout paths (/dev/cu.*) of USB serial ports with the given vendor and product
/// IDs into `buffer`, separated by newlines. Returns the number of bytes needed, excluding the terminator;
/// the output is truncated when that exceeds `capacity - 1`. Returns 0 on other platforms.
size_t y2io_serial_ports(uint16_t vendor, uint16_t product, char *buffer, size_t capacity);

#ifdef __cplusplus
}
#endif

#endif
