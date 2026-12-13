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

enum {
    Y2_TM30_OK = 0,
    Y2_TM30_BINS = 16,
    Y2_TM30_SAMPLES = 99,
    Y2_TM30_FIRST_NM = 380,
    Y2_TM30_POINTS = 401,
    Y2_CRI_SAMPLES = 14,
    Y2_METRICS_OK = 0
};

/* When status is Y2_TM30_OK, reason is NULL and every array pointer is set; otherwise reason says
   why TM-30 is unavailable and every array pointer is NULL. The arrays stay valid until
   y2_release_reading. rf_hj, rcs_hj and rhs_hj hold Y2_TM30_BINS values; cvg_reference_xy and
   cvg_test_xy hold Y2_TM30_BINS x,y pairs; rf_ces holds Y2_TM30_SAMPLES values; cri_r holds the
   CIE 13.3 special indices R1 to R14 (Y2_CRI_SAMPLES values); test_spd and
   reference_spd hold Y2_TM30_POINTS values from Y2_TM30_FIRST_NM in 1 nm steps, each scaled to a
   10° Y of 100. */
typedef struct {
    int status;
    const char *reason;
    double cct, duv, x, y, u, v, ra, r9, rf, rg;
    const double *rf_hj;
    const double *rcs_hj;
    const double *rhs_hj;
    const double *cvg_reference_xy;
    const double *cvg_test_xy;
    const double *rf_ces;
    const double *cri_r;
    const double *test_spd;
    const double *reference_spd;
} Y2Tm30;

/* When status is Y2_METRICS_OK, reason is NULL and every value is finite; otherwise reason says why
   the metrics are unavailable and every value is 0. Illuminance and melanopic_edi are in lux,
   irradiance (over min_nm to max_nm), blue_light_hazard and par in W/m², blue_light_efficacy in
   W/lm and ppfd in µmol/(m²·s). cct and duv are 0 when the light is more than 0.05 from the
   Planckian locus or its CCT is outside 1000 to 25000 K; dominant_nm is 0 for a purple. */
typedef struct {
    int status;
    const char *reason;
    double illuminance, irradiance, min_nm, max_nm, x, y, u, v, cct, duv;
    double peak_nm, dominant_nm, sp_ratio, melanopic_edi, melanopic_der;
    double blue_light_hazard, blue_light_efficacy, par, ppfd;
} Y2Metrics;

typedef struct {
    unsigned char red, green, blue;
} Y2Color;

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
Y2Tm30 y2_reading_tm30(const Y2Reading *reading);
Y2Color y2_bin_color(int bin);
Y2Color y2_sample_color(int sample);
Y2Metrics y2_reading_metrics(const Y2Reading *reading);
Y2Color y2_cri_color(int sample);
void y2_release_reading(Y2Reading *reading);
const char *y2_save_reading(Y2Reading *reading, const char *directory, const char **error);

#ifdef __cplusplus
}
#endif
