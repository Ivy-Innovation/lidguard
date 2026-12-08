/*
 * lidguard-smc: read the Mac's fans from the System Management Controller, and set them (root only).
 *
 *   lidguard-smc read              every fan's actual, minimum, maximum and target speed and its mode, as JSON
 *   lidguard-smc probe             every SMC key whose name starts with F, with its type, size and raw bytes (read-only)
 *   lidguard-smc set FAN auto      give fan FAN back to the Mac's own control (root only)
 *   lidguard-smc set FAN RPM       hold fan FAN at RPM, clamped to the fan's own minimum and maximum (root only)
 *   lidguard-smc version
 *
 * macOS has no public API for fans. They live in the SMC, reached through the AppleSMC IOKit service with the same
 * user-client call every fan tool uses (selector 2, an 80-byte key structure). Keys: FNum (the fan count), F<n>Ac
 * (actual), F<n>Mn (minimum), F<n>Mx (maximum), F<n>Tg (target), F<n>Md (mode: 0 automatic, 1 manual). Intel Macs store
 * speeds as fpe2 (unsigned 14.2 fixed point, big-endian); Apple silicon as flt (a little-endian 32-bit float).
 *
 * Reading works as any user. Writing needs root, and lidguard only ever writes through its root guard
 * (`lidguard-guard fan auto|RPM`), which checks FAN_CONTROL=1, clamps, and returns every fan to automatic on its own
 * schedule. This program refuses `set` unless it runs as root, and clamps again itself.
 *
 * On Apple silicon the mode write is retried for up to 10 s, since thermalmonitord holds the fans and lets go of them
 * slowly. Where the SMC has an Ftst key (earlier firmware), it is set to 1 first and cleared again once every fan reads
 * automatic, the sequence the open-source fan tools use; an M1 Max on macOS 26.5 has no Ftst and takes F<n>Md directly
 * (another fan tool was seen holding its fans that way). Where the keys a write needs are missing, `read` reports
 * "control": "unsupported" and `set` refuses (exit 3).
 *
 * Exit status: 0 done, 1 an SMC call failed, 2 refused (not root, no such fan), 3 unsupported on this Mac, 64 usage.
 */

#include <IOKit/IOKitLib.h>
#include <ctype.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define LIDGUARD_SMC_VERSION "0.2.0"

#define KERNEL_INDEX_SMC 2
#define SMC_CMD_READ_BYTES 5
#define SMC_CMD_WRITE_BYTES 6
#define SMC_CMD_READ_INDEX 8
#define SMC_CMD_READ_KEYINFO 9

#define MAX_FANS 8
#define RPM_CEILING 20000

typedef struct {
    char major;
    char minor;
    char build;
    char reserved[1];
    uint16_t release;
} smc_vers_t;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpu_plimit;
    uint32_t gpu_plimit;
    uint32_t mem_plimit;
} smc_plimit_t;

typedef struct {
    uint32_t data_size;
    uint32_t data_type;
    char data_attributes;
} smc_keyinfo_t;

typedef struct {
    uint32_t key;
    smc_vers_t vers;
    smc_plimit_t plimit;
    smc_keyinfo_t keyinfo;
    char result;
    char status;
    char data8;
    uint32_t data32;
    unsigned char bytes[32];
} smc_param_t;

_Static_assert(sizeof(smc_param_t) == 80, "the AppleSMC user client expects an 80-byte structure");

typedef struct {
    uint32_t type;
    uint32_t size;
    unsigned char bytes[32];
} smc_value_t;

static io_connect_t conn = 0;

static uint32_t fourcc(const char *s) {
    return ((uint32_t)(unsigned char)s[0] << 24) | ((uint32_t)(unsigned char)s[1] << 16) |
           ((uint32_t)(unsigned char)s[2] << 8) | (uint32_t)(unsigned char)s[3];
}

static void fourcc_str(uint32_t v, char out[5]) {
    out[0] = (char)(v >> 24);
    out[1] = (char)(v >> 16);
    out[2] = (char)(v >> 8);
    out[3] = (char)v;
    out[4] = '\0';
    for (int i = 0; i < 4; i++) {
        if (!isprint((unsigned char)out[i]) || out[i] == '"' || out[i] == '\\') out[i] = '?';
    }
}

static int smc_open(void) {
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!svc) return -1;
    kern_return_t kr = IOServiceOpen(svc, mach_task_self(), 0, &conn);
    IOObjectRelease(svc);
    return kr == KERN_SUCCESS ? 0 : -1;
}

static int smc_call(smc_param_t *in, smc_param_t *out) {
    size_t out_size = sizeof(*out);
    memset(out, 0, sizeof(*out));
    kern_return_t kr = IOConnectCallStructMethod(conn, KERNEL_INDEX_SMC, in, sizeof(*in), out, &out_size);
    if (kr != KERN_SUCCESS) return -1;
    return out->result == 0 ? 0 : -1;
}

static int smc_keyinfo(uint32_t key, smc_keyinfo_t *info) {
    smc_param_t in, out;
    memset(&in, 0, sizeof(in));
    in.key = key;
    in.data8 = SMC_CMD_READ_KEYINFO;
    if (smc_call(&in, &out) != 0) return -1;
    *info = out.keyinfo;
    return 0;
}

static int smc_read(const char *name, smc_value_t *val) {
    smc_param_t in, out;
    smc_keyinfo_t info;
    memset(val, 0, sizeof(*val));
    uint32_t key = fourcc(name);
    if (smc_keyinfo(key, &info) != 0) return -1;
    if (info.data_size == 0 || info.data_size > 32) return -1;
    memset(&in, 0, sizeof(in));
    in.key = key;
    in.keyinfo.data_size = info.data_size;
    in.data8 = SMC_CMD_READ_BYTES;
    if (smc_call(&in, &out) != 0) return -1;
    val->type = info.data_type;
    val->size = info.data_size;
    memcpy(val->bytes, out.bytes, info.data_size);
    return 0;
}

static int smc_write(const char *name, const smc_value_t *val) {
    smc_param_t in, out;
    smc_keyinfo_t info;
    uint32_t key = fourcc(name);
    if (smc_keyinfo(key, &info) != 0) return -1;
    if (info.data_size != val->size) return -1;
    memset(&in, 0, sizeof(in));
    in.key = key;
    in.keyinfo.data_size = val->size;
    in.data8 = SMC_CMD_WRITE_BYTES;
    memcpy(in.bytes, val->bytes, val->size);
    return smc_call(&in, &out);
}

static int key_exists(const char *name) {
    smc_keyinfo_t info;
    return smc_keyinfo(fourcc(name), &info) == 0 && info.data_size > 0;
}

/* A value as a number: the speed types (fpe2, flt) and the unsigned integers. Returns -1 for another type. */
static int decode(const smc_value_t *v, double *out) {
    if (v->type == fourcc("fpe2") && v->size == 2) {
        *out = (double)(((unsigned)v->bytes[0] << 8 | v->bytes[1])) / 4.0;
        return 0;
    }
    if (v->type == fourcc("flt ") && v->size == 4) {
        float f;
        memcpy(&f, v->bytes, 4);
        if (f != f) return -1;
        *out = (double)f;
        return 0;
    }
    if (v->type == fourcc("ui8 ") && v->size == 1) {
        *out = v->bytes[0];
        return 0;
    }
    if (v->type == fourcc("ui16") && v->size == 2) {
        *out = (double)((unsigned)v->bytes[0] << 8 | v->bytes[1]);
        return 0;
    }
    if (v->type == fourcc("ui32") && v->size == 4) {
        *out = (double)((uint32_t)v->bytes[0] << 24 | (uint32_t)v->bytes[1] << 16 | (uint32_t)v->bytes[2] << 8 |
                        v->bytes[3]);
        return 0;
    }
    return -1;
}

/* Encode NUMBER in the type and size of TEMPLATE (a value just read from the same key). */
static int encode(const smc_value_t *tmpl, double number, smc_value_t *out) {
    *out = *tmpl;
    memset(out->bytes, 0, sizeof(out->bytes));
    if (number < 0) number = 0;
    if (tmpl->type == fourcc("fpe2") && tmpl->size == 2) {
        unsigned raw = (unsigned)(number * 4.0 + 0.5);
        if (raw > 0xffff) raw = 0xffff;
        out->bytes[0] = (unsigned char)(raw >> 8);
        out->bytes[1] = (unsigned char)raw;
        return 0;
    }
    if (tmpl->type == fourcc("flt ") && tmpl->size == 4) {
        float f = (float)number;
        memcpy(out->bytes, &f, 4);
        return 0;
    }
    if (tmpl->type == fourcc("ui8 ") && tmpl->size == 1) {
        out->bytes[0] = (unsigned char)(number > 255 ? 255 : number);
        return 0;
    }
    if (tmpl->type == fourcc("ui16") && tmpl->size == 2) {
        unsigned raw = (unsigned)(number > 65535 ? 65535 : number);
        out->bytes[0] = (unsigned char)(raw >> 8);
        out->bytes[1] = (unsigned char)raw;
        return 0;
    }
    return -1;
}

static int read_number(const char *name, double *out) {
    smc_value_t v;
    if (smc_read(name, &v) != 0) return -1;
    return decode(&v, out);
}

/* The mode key differs in case between models: F<n>Md on Intel and most Apple silicon, F<n>md on some. */
static int mode_key(int fan, char out[5]) {
    snprintf(out, 5, "F%dMd", fan);
    if (key_exists(out)) return 0;
    snprintf(out, 5, "F%dmd", fan);
    if (key_exists(out)) return 0;
    return -1;
}

static int fan_count(void) {
    double n;
    if (read_number("FNum", &n) != 0) return -1;
    if (n < 0 || n > MAX_FANS) return -1;
    return (int)n;
}

/* How this Mac's fans can be set, from the keys it has: "apple-silicon" (a mode key and a target), "intel-md"
 * (a mode key and a target), "intel-fs" (the older FS! bitmask and a target), or "unsupported". */
static const char *control_path(int count) {
    char mk[5], tk[5];
    if (count <= 0) return "unsupported";
    snprintf(tk, sizeof(tk), "F%dTg", 0);
    if (!key_exists(tk)) return "unsupported";
#if defined(__arm64__) || defined(__aarch64__)
    if (mode_key(0, mk) == 0) return "apple-silicon";
    return "unsupported";
#else
    if (mode_key(0, mk) == 0) return "intel-md";
    if (key_exists("FS! ")) return "intel-fs";
    return "unsupported";
#endif
}

static void print_number(const char *name, const char *key) {
    double v;
    if (read_number(key, &v) == 0 && v >= 0 && v < 100000) {
        printf("\"%s\":%.0f", name, v);
    } else {
        printf("\"%s\":null", name);
    }
}

static const char *arch_name(void) {
#if defined(__arm64__) || defined(__aarch64__)
    return "arm64";
#elif defined(__x86_64__)
    return "x86_64";
#else
    return "unknown";
#endif
}

static int cmd_read(void) {
    int count = fan_count();
    if (count < 0) {
        printf("{\"schema\":\"lidguard-smc/1\",\"arch\":\"%s\",\"count\":null,\"control\":\"unsupported\",\"fans\":[]}\n",
               arch_name());
        fprintf(stderr, "lidguard-smc: this Mac's SMC has no readable fan count (FNum)\n");
        return 3;
    }
    printf("{\"schema\":\"lidguard-smc/1\",\"arch\":\"%s\",\"count\":%d,\"control\":\"%s\",\"fans\":[", arch_name(),
           count, control_path(count));
    for (int i = 0; i < count; i++) {
        char k[5], mk[5];
        double mode = -1;
        printf("%s\n{\"index\":%d,", i ? "," : "", i);
        snprintf(k, sizeof(k), "F%dAc", i);
        print_number("actual_rpm", k);
        putchar(',');
        snprintf(k, sizeof(k), "F%dMn", i);
        print_number("min_rpm", k);
        putchar(',');
        snprintf(k, sizeof(k), "F%dMx", i);
        print_number("max_rpm", k);
        putchar(',');
        snprintf(k, sizeof(k), "F%dTg", i);
        print_number("target_rpm", k);
        if (mode_key(i, mk) == 0 && read_number(mk, &mode) == 0) {
            printf(",\"mode\":\"%s\",\"mode_raw\":%.0f}", mode == 0 ? "auto" : mode == 1 ? "manual" : "unknown", mode);
        } else {
            printf(",\"mode\":\"unknown\",\"mode_raw\":null}");
        }
    }
    printf("%s]}\n", count ? "\n" : "");
    return 0;
}

static int cmd_probe(void) {
    double total;
    if (read_number("#KEY", &total) != 0 || total <= 0 || total > 100000) {
        fprintf(stderr, "lidguard-smc: cannot read the SMC key count (#KEY)\n");
        return 3;
    }
    printf("{\"schema\":\"lidguard-smc-probe/1\",\"arch\":\"%s\",\"keys\":%.0f,\"fan_keys\":[", arch_name(), total);
    int first = 1;
    for (uint32_t i = 0; i < (uint32_t)total; i++) {
        smc_param_t in, out;
        memset(&in, 0, sizeof(in));
        in.data8 = SMC_CMD_READ_INDEX;
        in.data32 = i;
        if (smc_call(&in, &out) != 0) continue;
        char name[5], type[5];
        fourcc_str(out.key, name);
        if (name[0] != 'F') continue;
        smc_value_t v;
        printf("%s\n{\"key\":\"%s\"", first ? "" : ",", name);
        first = 0;
        if (smc_read(name, &v) != 0) {
            printf(",\"readable\":false}");
            continue;
        }
        fourcc_str(v.type, type);
        printf(",\"type\":\"%s\",\"size\":%u,\"hex\":\"", type, v.size);
        for (uint32_t b = 0; b < v.size; b++) printf("%02x", v.bytes[b]);
        double n;
        if (decode(&v, &n) == 0) printf("\",\"value\":%.2f}", n); else printf("\",\"value\":null}");
    }
    printf("%s]}\n", first ? "" : "\n");
    return 0;
}

static int parse_uint(const char *s, int max_digits, long *out) {
    if (!s || !*s || (int)strlen(s) > max_digits) return -1;
    for (const char *p = s; *p; p++) {
        if (*p < '0' || *p > '9') return -1;
    }
    *out = strtol(s, NULL, 10);
    return 0;
}

static int write_number(const char *key, double number) {
    smc_value_t cur, next;
    if (smc_read(key, &cur) != 0) return -1;
    if (encode(&cur, number, &next) != 0) return -1;
    return smc_write(key, &next);
}

/* Older Intel Macs: FS! is a bitmask of the fans held at their target. */
static int set_fs_bit(int fan, int on) {
    double mask;
    if (read_number("FS! ", &mask) != 0) return -1;
    unsigned m = (unsigned)mask;
    if (on) m |= 1u << fan; else m &= ~(1u << fan);
    return write_number("FS! ", m);
}

static int all_auto(int count) {
    char mk[5];
    double mode;
    for (int i = 0; i < count; i++) {
        if (mode_key(i, mk) != 0 || read_number(mk, &mode) != 0) return 0;
        if (mode != 0) return 0;
    }
    return 1;
}

static int cmd_set(const char *fan_arg, const char *what) {
    long fan, rpm = 0;
    int to_auto = strcmp(what, "auto") == 0;
    if (parse_uint(fan_arg, 1, &fan) != 0) {
        fprintf(stderr, "lidguard-smc: the fan is a number from 0\n");
        return 64;
    }
    if (!to_auto && parse_uint(what, 5, &rpm) != 0) {
        fprintf(stderr, "lidguard-smc: set takes 'auto' or a whole number of RPM\n");
        return 64;
    }
    if (geteuid() != 0) {
        fprintf(stderr, "lidguard-smc: refused: setting a fan needs root (use: lidguard fan)\n");
        return 2;
    }
    if (smc_open() != 0) {
        fprintf(stderr, "lidguard-smc: cannot open the AppleSMC service\n");
        return 3;
    }
    int count = fan_count();
    if (count <= 0) {
        fprintf(stderr, "lidguard-smc: this Mac reports no fans\n");
        return 3;
    }
    if (fan >= count) {
        fprintf(stderr, "lidguard-smc: refused: there is no fan %ld (this Mac has %d)\n", fan, count);
        return 2;
    }
    const char *path = control_path(count);
    if (strcmp(path, "unsupported") == 0) {
        fprintf(stderr, "lidguard-smc: unsupported: this Mac's SMC lacks the keys a fan write needs\n");
        return 3;
    }
    char mk[5] = "", tk[5], mn[5], mx[5];
    snprintf(tk, sizeof(tk), "F%ldTg", fan);
    snprintf(mn, sizeof(mn), "F%ldMn", fan);
    snprintf(mx, sizeof(mx), "F%ldMx", fan);
    int has_mode = mode_key((int)fan, mk) == 0;

    if (to_auto) {
        int rc = 0;
        if (strcmp(path, "intel-fs") == 0) {
            rc = set_fs_bit((int)fan, 0);
        } else if (has_mode) {
            rc = write_number(mk, 0);
        } else {
            rc = -1;
        }
        if (rc != 0) {
            fprintf(stderr, "lidguard-smc: the SMC did not take automatic mode for fan %ld\n", fan);
            return 1;
        }
        if (strcmp(path, "apple-silicon") == 0 && key_exists("Ftst") && all_auto(count)) {
            if (write_number("Ftst", 0) != 0) {
                fprintf(stderr, "lidguard-smc: fan %ld is automatic, but Ftst could not be cleared\n", fan);
                return 1;
            }
        }
        printf("fan %ld: auto\n", fan);
        return 0;
    }

    double lo, hi;
    if (read_number(mn, &lo) != 0 || read_number(mx, &hi) != 0 || lo < 0 || hi <= 0 || lo > hi || hi > RPM_CEILING) {
        fprintf(stderr, "lidguard-smc: cannot read fan %ld's minimum and maximum, so it is not set\n", fan);
        return 1;
    }
    double target = (double)rpm;
    if (target < lo) target = lo;
    if (target > hi) target = hi;

    int ftst = strcmp(path, "apple-silicon") == 0 && key_exists("Ftst");
    if (strcmp(path, "apple-silicon") == 0) {
        if (ftst && write_number("Ftst", 1) != 0) {
            fprintf(stderr, "lidguard-smc: unsupported: the SMC refused Ftst=1, so fans cannot be held on this Mac\n");
            return 3;
        }
        int ok = 0;
        for (int tries = 0; tries < 20; tries++) {
            if (write_number(mk, 1) == 0) {
                ok = 1;
                break;
            }
            usleep(500000);
        }
        if (!ok) {
            if (ftst) write_number("Ftst", 0);
            fprintf(stderr, "lidguard-smc: unsupported: the SMC did not take manual mode for fan %ld within 10 s\n", fan);
            return 3;
        }
    } else if (strcmp(path, "intel-fs") == 0) {
        if (set_fs_bit((int)fan, 1) != 0) {
            fprintf(stderr, "lidguard-smc: the SMC did not take FS! for fan %ld\n", fan);
            return 1;
        }
    } else if (write_number(mk, 1) != 0) {
        fprintf(stderr, "lidguard-smc: the SMC did not take manual mode for fan %ld\n", fan);
        return 1;
    }
    if (write_number(tk, target) != 0) {
        fprintf(stderr, "lidguard-smc: the SMC did not take the target for fan %ld; returning it to automatic\n", fan);
        if (strcmp(path, "intel-fs") == 0) set_fs_bit((int)fan, 0); else write_number(mk, 0);
        return 1;
    }
    printf("fan %ld: %.0f rpm (asked %ld, range %.0f to %.0f)\n", fan, target, rpm, lo, hi);
    return 0;
}

static int usage(void) {
    fprintf(stderr, "usage: lidguard-smc read | probe | set FAN auto|RPM | version\n");
    return 64;
}

int main(int argc, char **argv) {
    if (argc < 2) return usage();
    const char *verb = argv[1];
    if (strcmp(verb, "version") == 0 && argc == 2) {
        printf("lidguard-smc %s\n", LIDGUARD_SMC_VERSION);
        return 0;
    }
    if (strcmp(verb, "set") == 0) {
        if (argc != 4) return usage();
        return cmd_set(argv[2], argv[3]);
    }
    if ((strcmp(verb, "read") == 0 || strcmp(verb, "probe") == 0) && argc == 2) {
        if (smc_open() != 0) {
            if (strcmp(verb, "read") == 0) {
                printf("{\"schema\":\"lidguard-smc/1\",\"arch\":\"%s\",\"count\":null,\"control\":\"unsupported\","
                       "\"fans\":[]}\n", arch_name());
            }
            fprintf(stderr, "lidguard-smc: cannot open the AppleSMC service\n");
            return 3;
        }
        return strcmp(verb, "read") == 0 ? cmd_read() : cmd_probe();
    }
    return usage();
}
