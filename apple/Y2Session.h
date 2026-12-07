#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct Y2Session Y2Session;
typedef struct Y2Reading Y2Reading;

typedef struct {
    double wavelength;
    double irradiance;
} Y2Sample;

typedef struct {
    const char *device;
    const char *exposure_status;
    double exposure_ms;
    size_t count;
} Y2ReadingInfo;

const char *y2_serial_ports(void);
Y2Session *y2_open(const char *port);
void y2_stop(Y2Session *session);
int y2_finished(const Y2Session *session);
const char *y2_error(Y2Session *session);
void y2_close(Y2Session *session);
void y2_stop_all(void);
int y2_all_finished(void);

Y2Reading *y2_take_reading(Y2Session *session);
Y2ReadingInfo y2_reading_info(const Y2Reading *reading);
Y2Sample y2_sample(const Y2Reading *reading, size_t index);
void y2_release_reading(Y2Reading *reading);
const char *y2_save_reading(Y2Reading *reading, const char *directory, const char **error);

#ifdef __cplusplus
}
#endif
