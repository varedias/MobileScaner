/*
 * In-device UDP replay for the fused MobileScaner pipeline.
 *
 * The host helper (tools/replay_pcap_to_udp.py) goes through the emulator's
 * QEMU UDP redirection, which drops a large fraction of the ~3 MB/s Mid-360
 * burst traffic. Running this tiny C tool inside the emulator (or on a phone)
 * sends the exact same raw Livox SDK2 payloads to 127.0.0.1:56301/56401 with
 * no host forwarding hop, which is the realistic "radar on the same LAN" path
 * for throughput/tracking validation.
 *
 * Build (emulator x86_64):
 *   %ANDROID_NDK%\toolchains\llvm\prebuilt\windows-x86_64\bin\x86_64-linux-android21-clang.cmd ^
 *       -O2 -std=c11 -o replay_udp.exe tools/replay_pcap_to_udp.c
 *   adb push replay_udp.exe /data/local/tmp/replay_udp
 *   adb shell chmod 755 /data/local/tmp/replay_udp
 *   adb shell /data/local/tmp/replay_udp /data/local/tmp/cap_short.pcap 1.0
 *
 * It parses classic PCAP (little-endian), extracts IPv4/UDP payloads destined
 * to radar ports 56301 (point) / 56401 (IMU) — including recordings with source
 * ports 56300/56400 -> +1 — and sends them at the capture timing. No files are
 * modified; only raw payloads are forwarded.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static uint32_t rd32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint16_t be16(const uint8_t *p) { return (uint16_t)(((uint16_t)p[0] << 8) | p[1]); }

typedef struct {
    uint64_t rel_ns;
    uint16_t dst_port;
    const uint8_t *payload;
    uint32_t len;
} Entry;

static double monotonic(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s <recording.zz|.pcap> [speed=1.0] [max_seconds=0]\n", argv[0]);
        return 2;
    }
    const char *path = argv[1];
    double speed = argc > 2 ? atof(argv[2]) : 1.0;
    double max_seconds = argc > 3 ? atof(argv[3]) : 0.0;
    if (speed <= 0) {
        fprintf(stderr, "speed must be > 0\n");
        return 2;
    }
    FILE *file = fopen(path, "rb");
    if (!file) {
        fprintf(stderr, "open %s: %s\n", path, strerror(errno));
        return 1;
    }
    fseek(file, 0, SEEK_END);
    long size = ftell(file);
    fseek(file, 0, SEEK_SET);
    if (size < 24) {
        fprintf(stderr, "file too short\n");
        return 1;
    }
    uint8_t *data = (uint8_t *)malloc((size_t)size);
    if (!data) {
        fprintf(stderr, "out of memory (%ld bytes)\n", size);
        return 1;
    }
    if (fread(data, 1, (size_t)size, file) != (size_t)size) {
        fprintf(stderr, "read failed\n");
        return 1;
    }
    fclose(file);
    uint32_t magic = rd32(data);
    if (magic != 0xa1b2c3d4u && magic != 0xa1b23c4du) {
        fprintf(stderr, "not a little-endian classic PCAP (magic=0x%08x)\n", magic);
        return 1;
    }
    int nano = magic == 0xa1b23c4du;
    uint32_t link_type = rd32(data + 20);
    if (link_type != 101 && link_type != 1) {
        fprintf(stderr, "unsupported linktype %u (raw IP=101 / Ethernet=1 supported)\n", link_type);
        return 1;
    }

    size_t capacity = 65536, count = 0;
    Entry *entries = (Entry *)malloc(capacity * sizeof(Entry));
    if (!entries) return 1;
    uint64_t first_ns = 0;
    size_t off = 24;
    while (off + 16 <= (size_t)size) {
        uint32_t sec = rd32(data + off);
        uint32_t frac = rd32(data + off + 4);
        uint32_t incl = rd32(data + off + 8);
        off += 16;
        if (off + incl > (size_t)size) break;
        const uint8_t *frame = data + off;
        off += incl;
        uint64_t ns = (uint64_t)sec * 1000000000ull + (uint64_t)frac * (nano ? 1ull : 1000ull);
        const uint8_t *ip = NULL;
        if (link_type == 101) {
            ip = frame;
        } else {
            if (incl < 14 || be16(frame + 12) != 0x0800) continue;
            ip = frame + 14;
        }
        if (frame + incl - ip < 28) continue;
        if ((ip[0] >> 4) != 4) continue;
        size_t ihl = (size_t)(ip[0] & 0x0f) * 4;
        if (ihl < 20 || frame + incl - ip < (long)(ihl + 8)) continue;
        if (ip[9] != 17) continue; /* UDP */
        uint16_t src = be16(ip + ihl);
        uint16_t dst = be16(ip + ihl + 2);
        uint16_t udp_len = be16(ip + ihl + 4);
        if (udp_len < 8) continue;
        size_t payload_len = (size_t)udp_len - 8;
        const uint8_t *payload = ip + ihl + 8;
        if (payload + payload_len > frame + incl) payload_len = (size_t)(frame + incl - payload);
        if (payload_len == 0) continue;
        if ((src == 56300 || src == 56400) && dst != 56301 && dst != 56401) dst = (uint16_t)(src + 1);
        if (dst != 56301 && dst != 56401) continue;
        if (first_ns == 0) first_ns = ns;
        uint64_t rel = ns > first_ns ? ns - first_ns : 0;
        if (max_seconds > 0 && rel > (uint64_t)(max_seconds * 1e9)) break;
        if (count == capacity) {
            capacity *= 2;
            Entry *grown = (Entry *)realloc(entries, capacity * sizeof(Entry));
            if (!grown) return 1;
            entries = grown;
        }
        entries[count].rel_ns = rel;
        entries[count].dst_port = dst;
        entries[count].payload = payload;
        entries[count].len = (uint32_t)payload_len;
        count++;
    }
    if (count == 0) {
        fprintf(stderr, "no Mid-360 payloads found (ports 56301/56401)\n");
        return 2;
    }

    int sock_point = socket(AF_INET, SOCK_DGRAM, 0);
    int sock_imu = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock_point < 0 || sock_imu < 0) {
        perror("socket");
        return 1;
    }
    struct sockaddr_in target;
    memset(&target, 0, sizeof(target));
    target.sin_family = AF_INET;
    target.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    printf("replay %zu packets (span %.2f s) at %.2fx -> 127.0.0.1:56301/56401\n",
           count, (double)(entries[count - 1].rel_ns) * 1e-9, speed);
    fflush(stdout);
    double start = monotonic();
    size_t sent_point = 0, sent_imu = 0, failed = 0;
    for (size_t i = 0; i < count; i++) {
        double target_time = start + ((double)entries[i].rel_ns * 1e-9) / speed;
        double delay = target_time - monotonic();
        while (delay > 0.00005) {
            struct timespec ts;
            ts.tv_sec = (time_t)delay;
            ts.tv_nsec = (long)((delay - (double)ts.tv_sec) * 1e9);
            if (ts.tv_nsec < 0) ts.tv_nsec = 0;
            nanosleep(&ts, NULL);
            delay = target_time - monotonic();
        }
        target.sin_port = htons(entries[i].dst_port);
        int fd = entries[i].dst_port == 56301 ? sock_point : sock_imu;
        ssize_t n = sendto(fd, entries[i].payload, entries[i].len, 0,
                           (struct sockaddr *)&target, sizeof(target));
        if (n < 0) {
            failed++;
        } else if (entries[i].dst_port == 56301) {
            sent_point++;
        } else {
            sent_imu++;
        }
    }
    printf("done: point=%zu imu=%zu failed=%zu elapsed=%.2fs\n",
           sent_point, sent_imu, failed, monotonic() - start);
    close(sock_point);
    close(sock_imu);
    free(entries);
    free(data);
    return 0;
}
