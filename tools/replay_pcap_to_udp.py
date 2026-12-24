#!/usr/bin/env python3
"""Replay the UDP payloads of a classic mid-360 PCAP to localhost.

Test utility for the fused live pipeline: the app's `UdpCaptureService` owns
radar ports 56301 (point cloud) / 56401 (IMU) on the Android device. Forward
those ports with adb and replay a recorded `.pcap` (same format as `.zz`)
from this PC to localhost at the original packet timing:

    adb forward tcp:56301 tcp:56301
    adb forward tcp:56401 tcp:56401
    python tools/replay_pcap_to_udp.py ../TestData/cap_short.pcap --speed 1.0

Only payloads whose UDP destination is 56301/56401 (or whose source is
56300/56400 -> +1) are forwarded, as raw Livox SDK2 payloads, exactly like a
Mid-360 targeting the phone. No PCAP file is modified.
"""
from __future__ import annotations

import argparse
import socket
import struct
import sys
import time
from typing import Iterator, Tuple

RADAR_PORTS = {56301: "point", 56401: "imu"}


def read_pcap(path: str) -> Iterator[Tuple[int, bytes]]:
    """Yield (capture timestamp in ns, packet bytes) from a classic PCAP."""
    with open(path, "rb") as handle:
        header = handle.read(24)
        if len(header) < 24:
            raise ValueError("PCAP 文件过短")
        magic = struct.unpack("<I", header[:4])[0]
        if magic == 0xA1B2C3D4:
            endian, nano = "<", False
        elif magic == 0xD4C3B2A1:
            endian, nano = ">", False
        elif magic == 0xA1B23C4D:
            endian, nano = "<", True
        elif magic == 0x4D3CB2A1:
            endian, nano = ">", True
        else:
            raise ValueError(f"不是 classic PCAP（magic=0x{magic:08X}）")
        link_type = struct.unpack(endian + "I", header[20:24])[0]
        if link_type not in (1, 101, 113, 228):
            raise ValueError(f"不支持的 linktype={link_type}")
        while True:
            record = handle.read(16)
            if len(record) < 16:
                break
            sec, frac, incl_len, _orig = struct.unpack(endian + "IIII", record)
            data = handle.read(incl_len)
            if len(data) < incl_len:
                break
            ns = sec * 1_000_000_000 + (frac if nano else frac * 1000)
            yield ns, data


def udp_payload(link_type: int, frame: bytes) -> Tuple[int, int, bytes] | None:
    """Return (src_port, dst_port, udp_payload) for an IPv4/UDP packet."""
    offset = 0
    if link_type == 1:
        if len(frame) < 14:
            return None
        ethertype = struct.unpack(">H", frame[12:14])[0]
        if ethertype != 0x0800:
            return None
        offset = 14
    elif link_type == 113:
        if len(frame) < 16 or struct.unpack(">H", frame[14:16])[0] != 0x0800:
            return None
        offset = 16
    elif link_type == 228:
        if len(frame) < 14 or frame[0] >> 4 != 4:
            return None
        offset = 0
    if len(frame) < offset + 20:
        return None
    version_ihl = frame[offset]
    if version_ihl >> 4 != 4:
        return None
    ihl = (version_ihl & 0x0F) * 4
    if len(frame) < offset + ihl + 8:
        return None
    if frame[offset + 9] != 17:  # UDP
        return None
    src_port, dst_port, upd_len = struct.unpack(
        ">HHH", frame[offset + ihl : offset + ihl + 6]
    )
    payload_start = offset + ihl + 8
    payload_end = min(len(frame), payload_start + max(0, upd_len - 8))
    return src_port, dst_port, frame[payload_start:payload_end]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pcap")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--speed", type=float, default=1.0, help="replay speed (>0)")
    parser.add_argument(
        "--max-seconds", type=float, default=0.0, help="stop after N capture seconds (0=all)"
    )
    args = parser.parse_args()
    if args.speed <= 0:
        parser.error("--speed must be > 0")

    packets: list[Tuple[int, int, int, bytes]] = []
    # Read the global header for the link type; read_pcap() handles timestamps.
    with open(args.pcap, "rb") as handle:
        header = handle.read(24)
    magic = struct.unpack("<I", header[:4])[0]
    endian = "<" if magic in (0xA1B2C3D4, 0xA1B23C4D) else ">"
    link_type = struct.unpack(endian + "I", header[20:24])[0]

    first_ns: int | None = None
    for ns, frame in read_pcap(args.pcap):
        parsed = udp_payload(link_type, frame)
        if parsed is None:
            continue
        src, dst, payload = parsed
        if not payload:
            continue
        if src in (56300, 56400) and dst not in RADAR_PORTS:
            dst = src + 1  # recordings made before the radar target port was fixed
        if dst not in RADAR_PORTS:
            continue
        if first_ns is None:
            first_ns = ns
        relative = ns - first_ns
        if args.max_seconds > 0 and relative > args.max_seconds * 1_000_000_000:
            break
        packets.append((relative, dst, src, payload))

    if not packets:
        print("PCAP 中没有发往 56301/56401 的 Mid-360 数据", file=sys.stderr)
        return 2

    sockets = {
        56301: socket.socket(socket.AF_INET, socket.SOCK_DGRAM),
        56401: socket.socket(socket.AF_INET, socket.SOCK_DGRAM),
    }
    print(
        f"replay {len(packets)} packets from {args.pcap} at {args.speed}x -> {args.host}:56301/56401 "
        f"(capture span {packets[-1][0] / 1e9:.2f}s)",
        flush=True,
    )
    start = time.monotonic()
    sent_points = sent_imu = 0
    try:
        for relative, dst, src, payload in packets:
            target = start + relative / 1e9 / args.speed
            delay = target - time.monotonic()
            if delay > 0:
                time.sleep(delay)
            sockets[dst].sendto(payload, (args.host, dst))
            if dst == 56301:
                sent_points += 1
            else:
                sent_imu += 1
    except KeyboardInterrupt:
        pass
    finally:
        for sock in sockets.values():
            sock.close()
    print(f"done: point={sent_points} imu={sent_imu}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
