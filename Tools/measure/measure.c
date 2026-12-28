// measure - power cost of processes as end-minus-start differences. No sudo.
//
//   measure [-d seconds] [-b idle|typing] [-l label] [-j] <pid|name> ...
//   measure --selftest
//
// Own processes are read with proc_pid_rusage. Processes of other users are
// refused by the kernel, so those fall back to /usr/bin/top (setuid root), which
// has less precision and no energy counter. GPU time comes from the IORegistry.
//
// Wakeups: on this M2 the kernel's "idle wakeups" counter stays near 0 even for a
// 20 Hz timer. Interrupt wakeups count timers, but not messages from other
// processes; context switches (csw) include both and are an upper bound. For
// 'top' processes only context switches are usable.
#include <errno.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>

#define MAX_P 32
enum { SRC_NONE, SRC_RUSAGE, SRC_TOP };

typedef struct {
    int src, err;
    uint64_t start_id;                       // detects PID reuse / restart
    double t, cpu_s, cpu_p_s, energy_mj, gpu_ms;
    uint64_t wk_int, wk_idle, csw, instr;
    double foot_mb, peak_mb;
    bool gpu_known;
} Snap;

static double now_s(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9; }

static double ticks_s(uint64_t t) {          // rusage CPU times are mach ticks
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)t * tb.numer / tb.denom / 1e9;
}

static double parse_mem_mb(const char *s) {
    char *e; double v = strtod(s, &e);
    switch (*e) { case 'B': return v / 1048576; case 'K': return v / 1024;
                  case 'G': return v * 1024; default: return v; }
}

static double parse_time_s(const char *s) {  // [hh:]mm:ss[.cc]
    double total = 0; const char *p = s;
    for (;;) { char *e; total = total * 60 + strtod(p, &e); if (*e != ':') return total; p = e + 1; }
}

static bool snap_top(int pid, Snap *s) {
    char cmd[160], line[512]; bool ok = false;
    snprintf(cmd, sizeof cmd, "/usr/bin/top -l 1 -pid %d -stats pid,time,idlew,csw,mem 2>/dev/null", pid);
    FILE *f = popen(cmd, "r");
    if (!f) return false;
    while (fgets(line, sizeof line, f)) {
        int p; char tm[64], wk[64], cs[64], mem[64];
        if (sscanf(line, "%d%*[*+-]%63s %63s %63s %63s", &p, tm, wk, cs, mem) != 5 &&
            sscanf(line, "%d %63s %63s %63s %63s", &p, tm, wk, cs, mem) != 5) continue;
        if (p != pid || !strchr(tm, ':')) continue;
        s->cpu_s = parse_time_s(tm);
        s->wk_idle = strtoull(wk, NULL, 10);
        s->csw = strtoull(cs, NULL, 10);
        s->foot_mb = parse_mem_mb(mem);
        ok = true;
    }
    pclose(f);
    return ok;
}

// GPU time per process, summed over all its Metal queues.
static bool gpu_ms(int pid, double *out) {
    io_iterator_t it; bool found = false; double ns = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it)) return false;
    io_registry_entry_t acc, c;
    while ((acc = IOIteratorNext(it))) {
        io_iterator_t kids;
        found = true;
        if (!IORegistryEntryGetChildIterator(acc, kIOServicePlane, &kids)) {
            while ((c = IOIteratorNext(kids))) {
                CFStringRef who = IORegistryEntryCreateCFProperty(c, CFSTR("IOUserClientCreator"), NULL, 0);
                char b[128] = ""; int p = -1;
                if (who && CFGetTypeID(who) == CFStringGetTypeID())
                    CFStringGetCString(who, b, sizeof b, kCFStringEncodingUTF8);
                if (sscanf(b, "pid %d", &p) == 1 && p == pid) {
                    CFArrayRef use = IORegistryEntryCreateCFProperty(c, CFSTR("AppUsage"), NULL, 0);
                    if (use && CFGetTypeID(use) == CFArrayGetTypeID())
                        for (CFIndex i = 0; i < CFArrayGetCount(use); i++) {
                            CFDictionaryRef d = CFArrayGetValueAtIndex(use, i); int64_t v = 0;
                            CFNumberRef n = CFDictionaryGetValue(d, CFSTR("accumulatedGPUTime"));
                            if (n && CFNumberGetValue(n, kCFNumberSInt64Type, &v)) ns += v;
                        }
                    if (use) CFRelease(use);
                }
                if (who) CFRelease(who);
                IOObjectRelease(c);
            }
            IOObjectRelease(kids);
        }
        IOObjectRelease(acc);
    }
    IOObjectRelease(it);
    *out = ns / 1e6;
    return found;
}

static Snap snap(int pid) {
    Snap s = {0};
    struct proc_bsdshortinfo bi;
    s.gpu_known = gpu_ms(pid, &s.gpu_ms);
    struct rusage_info_v6 r;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&r) == 0) {
        s.t = now_s();
        s.src = SRC_RUSAGE;
        s.start_id = r.ri_proc_start_abstime;
        s.cpu_s = ticks_s(r.ri_user_time + r.ri_system_time);
        s.cpu_p_s = ticks_s(r.ri_user_ptime + r.ri_system_ptime);
        s.energy_mj = r.ri_energy_nj / 1e6;
        s.wk_int = r.ri_interrupt_wkups;
        s.wk_idle = r.ri_pkg_idle_wkups;
        s.instr = r.ri_instructions;
        struct proc_taskinfo ti;
        if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, sizeof ti) == sizeof ti) s.csw = (uint32_t)ti.pti_csw;
        s.foot_mb = r.ri_phys_footprint / 1048576.0;
        s.peak_mb = r.ri_lifetime_max_phys_footprint / 1048576.0;
        return s;
    }
    s.err = errno;
    if (s.err == EPERM && snap_top(pid, &s)) {
        s.t = now_s();
        s.src = SRC_TOP;
        if (proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &bi, sizeof bi) == sizeof bi) s.start_id = bi.pbsi_pid;
    }
    return s;
}

static void name_of(int pid, char *out, size_t n) {
    struct proc_bsdshortinfo bi;
    if (proc_name(pid, out, (uint32_t)n) > 0) return;
    if (proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &bi, sizeof bi) == sizeof bi)
        snprintf(out, n, "%s", bi.pbsi_comm);
    else snprintf(out, n, "?");
}

static int add_target(const char *a, int *pids, int n) {
    char *e; long v = strtol(a, &e, 10);
    if (*a && !*e) { if (n < MAX_P) pids[n++] = (int)v; return n; }
    static int all[16384]; char nm[256]; int before = n;
    int cnt = proc_listallpids(all, sizeof all);
    for (int i = 0; i < cnt && n < MAX_P; i++) {
        name_of(all[i], nm, sizeof nm);
        if (!strcmp(nm, a)) pids[n++] = all[i];
    }
    if (n == before) fprintf(stderr, "measure: no process named '%s'\n", a);
    return n;
}

static const char *verdict(double v, double limit) { return v < limit ? "OK" : "OVER"; }

// Returns 0 when every target was measured, 1 otherwise.
static int run(int *pids, int n, double secs, const char *budget, const char *label, bool json) {
    Snap a[MAX_P], b[MAX_P]; char nm[MAX_P][256]; int bad = 0;
    for (int i = 0; i < n; i++) { name_of(pids[i], nm[i], sizeof nm[i]); a[i] = snap(pids[i]); }
    usleep((useconds_t)(secs * 1e6));
    for (int i = 0; i < n; i++) b[i] = snap(pids[i]);

    if (!json) {
        if (label) printf("# %s\n", label);
        printf("%-7s %-18s %-7s %6s %9s %8s %8s %8s %9s %8s %8s %8s %7s\n", "PID", "NAME", "SOURCE", "SECS",
               "CPU ms", "CPU %", "int wk/s", "csw/s", "energy mJ", "avg mW", "GPU ms", "foot MB", "dMB");
    }
    for (int i = 0; i < n; i++) {
        Snap *x = &a[i], *y = &b[i];
        const char *why = NULL;
        if (x->src == SRC_NONE)
            why = x->err == ESRCH ? "no such process" :
                  x->err == EPERM ? "not permitted for this user, and top gave no data" : strerror(x->err);
        else if (y->src == SRC_NONE) why = "process ended during the measurement";
        else if (x->src != y->src || x->start_id != y->start_id) why = "process was replaced during the measurement";
        if (why) {
            bad = 1;
            if (json) printf("{\"pid\":%d,\"name\":\"%s\",\"error\":\"%s\"}\n", pids[i], nm[i], why);
            else printf("%-7d %-18.18s UNREADABLE: %s\n", pids[i], nm[i], why);
            continue;
        }
        bool ru = x->src == SRC_RUSAGE;
        double dt = y->t - x->t, cpu = y->cpu_s - x->cpu_s, pct = cpu / dt * 100;
        double wi = (y->wk_int - x->wk_int) / dt, wd = (y->wk_idle - x->wk_idle) / dt;
        double cs = (ru ? (uint32_t)(y->csw - x->csw) : y->csw - x->csw) / dt;
        double en = y->energy_mj - x->energy_mj, gpu = y->gpu_ms - x->gpu_ms;
        if (gpu < 0) gpu = 0;                 // a Metal queue was closed meanwhile
        if (json) {
            printf("{\"pid\":%d,\"name\":\"%s\",\"source\":\"%s\",\"seconds\":%.3f,\"cpu_ms\":%.3f,\"cpu_pct\":%.4f,"
                   "\"idle_wakeups_per_s\":%.3f,\"csw_per_s\":%.3f,", pids[i], nm[i], ru ? "rusage" : "top", dt, cpu * 1e3, pct, wd, cs);
            if (ru) printf("\"interrupt_wakeups_per_s\":%.3f,\"energy_mj\":%.4f,\"avg_mw\":%.4f,\"p_core_share\":%.3f,"
                           "\"instructions\":%llu,\"footprint_peak_mb\":%.2f,", wi, en, en / dt,
                           cpu > 0 ? (y->cpu_p_s - x->cpu_p_s) / cpu : 0, y->instr - x->instr, y->peak_mb);
            if (y->gpu_known) printf("\"gpu_ms\":%.3f,", gpu);
            printf("\"footprint_mb\":%.2f,\"footprint_delta_mb\":%.2f}\n", y->foot_mb, y->foot_mb - x->foot_mb);
        } else {
            char c1[24] = "n/a", c2[24] = "n/a", c3[24] = "n/a", c4[24] = "n/a";
            if (ru) {
                snprintf(c1, 24, "%.2f", wi); snprintf(c2, 24, "%.3f", en); snprintf(c3, 24, "%.3f", en / dt);
            }
            if (y->gpu_known) snprintf(c4, 24, "%.2f", gpu);
            printf("%-7d %-18.18s %-7s %6.1f %9.2f %8.3f %8s %8.2f %9s %8s %8s %8.1f %+7.2f\n", pids[i], nm[i],
                   ru ? "rusage" : "top", dt, cpu * 1e3, pct, c1, cs, c2, c3, c4, y->foot_mb, y->foot_mb - x->foot_mb);
        }
        if (budget && !json) {
            bool idle = !strcmp(budget, "idle");
            double lim = idle ? 0.1 : 3.0;
            printf("        budget %s: CPU < %.1f %% %s", budget, lim, verdict(pct, lim));
            if (idle) {
                // Interrupt wakeups count timers, not being woken by another process's message.
                printf(", wakeups < 1/s %s", ru && wi >= 1 ? "OVER" : cs < 1 ? "OK" :
                       ru ? "UNCLEAR (timers below 1/s, but csw/s is not)" : "UNKNOWN (only csw/s available)");
                if (y->gpu_known) printf(", GPU none %s", gpu < 0.01 ? "OK" : "OVER");
            }
            printf(", footprint < 60 MB %s\n", verdict(y->foot_mb, 60));
        }
    }
    if (!json) for (int i = 0; i < n; i++) if (b[i].src == SRC_TOP) {
        puts("  source 'top': process of another user. CPU steps of 10 ms, no wakeup or energy counter; csw/s is an upper bound for wakeups.");
        break;
    }
    fflush(stdout);
    return bad;
}

// Children with known behaviour: a sleeper, a 20 Hz waker, and one spinning 1 s.
static int selftest(void) {
    pid_t p[3]; int fails = 0;
    for (int k = 0; k < 3; k++) if (!(p[k] = fork())) {
        if (k == 0) sleep(60);
        if (k == 1) for (int i = 0; i < 1200; i++) usleep(50000);
        if (k == 2) {
            usleep(300000);                   // start after the first snapshot
            while (clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) < 1000000000ull) ;
            sleep(60);
        }
        _exit(0);
    }
    usleep(100000);
    Snap a[3], b[3];
    for (int k = 0; k < 3; k++) a[k] = snap(p[k]);
    sleep(5);
    for (int k = 0; k < 3; k++) b[k] = snap(p[k]);
    const char *nm[3] = {"sleeper", "waker 20 Hz", "spinner 1 s"};
    for (int k = 0; k < 3; k++) {
        double dt = b[k].t - a[k].t, cpu = (b[k].cpu_s - a[k].cpu_s) * 1e3;
        double w = (b[k].wk_int - a[k].wk_int) / dt, wd = (b[k].wk_idle - a[k].wk_idle) / dt;
        double en = b[k].energy_mj - a[k].energy_mj;
        bool ok = a[k].src == SRC_RUSAGE && b[k].src == SRC_RUSAGE &&
                  (k == 0 ? cpu < 1 && w < 0.5 : k == 1 ? w > 14 && w < 24 && cpu < 50
                                                        : cpu > 950 && cpu < 1050 && en > 50);
        printf("%-12s %.2f s  CPU %8.2f ms  int wk/s %6.2f  idle wk/s %6.2f  energy %9.3f mJ  %s\n",
               nm[k], dt, cpu, w, wd, en, ok ? "PASS" : "FAIL");
        fails += !ok;
        kill(p[k], SIGKILL);                  // only our own children
        waitpid(p[k], NULL, 0);
    }
    return fails != 0;
}

int main(int argc, char **argv) {
    double secs = 30; const char *budget = NULL, *label = NULL; bool json = false; int pids[MAX_P], n = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--selftest")) return selftest();
        else if (!strcmp(argv[i], "-j")) json = true;
        else if (!strcmp(argv[i], "-d") && i + 1 < argc) secs = atof(argv[++i]);
        else if (!strcmp(argv[i], "-b") && i + 1 < argc) budget = argv[++i];
        else if (!strcmp(argv[i], "-l") && i + 1 < argc) label = argv[++i];
        else if (argv[i][0] == '-') { n = 0; break; }
        else n = add_target(argv[i], pids, n);
    }
    if (!n || secs <= 0 || secs > 4000 || (budget && strcmp(budget, "idle") && strcmp(budget, "typing"))) {
        fputs("usage: measure [-d seconds] [-b idle|typing] [-l label] [-j] <pid|name> ...\n"
              "       measure --selftest\n", stderr);
        return 2;
    }
    return run(pids, n, secs, budget, label, json);
}
