/* A stand-in libnvidia-ml for testing divine-gpu: one "RTX 5060 Laptop GPU". Offsets persist in $FAKE_NVML_STATE
   ("core mem"), every set is appended to $FAKE_NVML_LOG, $FAKE_NVML_LOCKED=1 refuses offsets like a vendor lock. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct { unsigned int version; int type; int pstate; int offset; int min; int max; } off_t1;
static int core, mem;
static void load(void) { FILE *f = fopen(getenv("FAKE_NVML_STATE"), "r"); core = mem = 0; if (f) { if (fscanf(f, "%d %d", &core, &mem) != 2) core = mem = 0; fclose(f); } }
/* Write-then-rename, so a reader never sees the file empty halfway through a write. */
static void save(const char *api) { char tmp[4096]; snprintf(tmp, sizeof tmp, "%s.tmp", getenv("FAKE_NVML_STATE"));
    FILE *f = fopen(tmp, "w"); fprintf(f, "%d %d\n", core, mem); fclose(f); rename(tmp, getenv("FAKE_NVML_STATE"));
    f = fopen(getenv("FAKE_NVML_LOG"), "a"); if (f) { fprintf(f, "%s %d %d\n", api, core, mem); fclose(f); } }
static int locked(void) { const char *l = getenv("FAKE_NVML_LOCKED"); return l && *l == '1'; }
int nvmlInit_v2(void) { return 0; }
int nvmlDeviceGetCount_v2(unsigned *n) { *n = 1; return 0; }
int nvmlDeviceGetHandleByIndex_v2(unsigned i, void **h) { *h = (void *)0x1; return 0; }
const char *nvmlErrorString(int r) { return r == 3 ? "Not Supported" : r == 4 ? "Insufficient Permissions" : "Unknown Error"; }
int nvmlDeviceGetName(void *h, char *b, unsigned n) { snprintf(b, n, "NVIDIA GeForce RTX 5060 Laptop GPU"); return 0; }
int nvmlSystemGetDriverVersion(char *b, unsigned n) { snprintf(b, n, "%s", getenv("FAKE_NVML_DRIVER") ? getenv("FAKE_NVML_DRIVER") : "620.85.02"); return 0; }
int nvmlDeviceGetClockInfo(void *h, int t, unsigned *v) { load(); *v = t == 0 ? 2100 + core : 7000 + mem / 2; return 0; }
int nvmlDeviceGetMaxClockInfo(void *h, int t, unsigned *v) { *v = t == 0 ? 3090 : 7001; return 0; }
int nvmlDeviceGetTemperature(void *h, int s, unsigned *v) { *v = 71; return 0; }
int nvmlDeviceGetPowerUsage(void *h, unsigned *v) { *v = 98500; return 0; }
#ifndef OLD_ONLY
int nvmlDeviceGetClockOffsets(void *h, off_t1 *o) {
    if (o->version != (sizeof(off_t1) | (1u << 24))) return 6; /* NVML_ERROR_ARGUMENT_VERSION_MISMATCH-ish */
    load(); o->offset = o->type == 0 ? core : mem;
    if (locked()) { o->min = o->max = 0; } else if (o->type == 0) { o->min = -200; o->max = 1000; } else { o->min = -1000; o->max = 3000; }
    return 0; }
int nvmlDeviceSetClockOffsets(void *h, off_t1 *o) {
    if (o->version != (sizeof(off_t1) | (1u << 24))) return 6;
    if (locked()) return 3;
    load(); if (o->type == 0) core = o->offset; else if (o->type == 2) mem = o->offset; else return 2;
    save("new"); return 0; }
#endif
int nvmlDeviceGetGpcClkVfOffset(void *h, int *v) { load(); *v = core; return 0; }
int nvmlDeviceGetMemClkVfOffset(void *h, int *v) { load(); *v = mem; return 0; }
int nvmlDeviceGetGpcClkMinMaxVfOffset(void *h, int *lo, int *hi) { if (locked()) return 3; *lo = -200; *hi = 1000; return 0; }
int nvmlDeviceGetMemClkMinMaxVfOffset(void *h, int *lo, int *hi) { if (locked()) return 3; *lo = -1000; *hi = 3000; return 0; }
int nvmlDeviceSetGpcClkVfOffset(void *h, int v) { if (locked()) return 3; load(); core = v; save("old"); return 0; }
int nvmlDeviceSetMemClkVfOffset(void *h, int v) { if (locked()) return 3; load(); mem = v; save("old"); return 0; }
