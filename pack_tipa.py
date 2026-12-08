#!/usr/bin/env python3
"""把 .app 目录 / .ipa / .tipa 重新封成 TrollStore 可导入的 .tipa

封装约定（与逆向出的原包一致）：
  - 顶层只有一个 Payload/ 目录
  - 无目录项、无 extra field、无注释
  - create_system=3(Unix) / version=20 / flag_bits=0
  - deflate level 6
  - 常规文件 0644，主程序与 .dylib 0755

用法:
  python3 pack_tipa.py --app build/Observer.app --out 观测者.tipa
  python3 pack_tipa.py --ipa 某个.ipa --out 某个.tipa
  python3 pack_tipa.py --app build/Observer.app --out x.tipa --stamp 2026-11-17T02:43:36
"""
import argparse
import io
import os
import sys
import time
import zipfile


def _zi(arcname: str, mode: int, stamp):
    zi = zipfile.ZipInfo(arcname, date_time=stamp)
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.create_system = 3
    zi.create_version = 20
    zi.extract_version = 20
    zi.external_attr = (0o100000 | mode) << 16
    zi.internal_attr = 0
    zi.flag_bits = 0
    return zi


def collect_app(app_dir: str):
    app_dir = os.path.abspath(app_dir)
    name = os.path.basename(app_dir)
    exe = name[:-4] if name.endswith(".app") else name
    out = []
    for cur, dirs, files in os.walk(app_dir):
        dirs.sort()
        for f in sorted(files):
            full = os.path.join(cur, f)
            inner = os.path.relpath(full, app_dir).replace(os.sep, "/")
            arc = f"Payload/{name}/{inner}"
            mode = 0o755 if (f == exe or f.endswith((".dylib", ".so"))) else 0o644
            out.append((arc, open(full, "rb").read(), mode))
    return out


def collect_archive(path: str):
    out = []
    with zipfile.ZipFile(path) as z:
        for i in z.infolist():
            if i.is_dir():
                continue
            if not i.filename.startswith("Payload/"):
                continue
            mode = 0o755 if ((i.external_attr >> 16) & 0o111) else 0o644
            out.append((i.filename, z.read(i), mode))
    return out


def parse_stamp(s: str):
    for fmt in ("%Y-%m-%dT%H:%M:%S", "%Y-%m-%d %H:%M:%S"):
        try:
            t = time.strptime(s, fmt)
            return t[:6]
        except ValueError:
            pass
    sys.exit(f"--stamp 格式应为 YYYY-MM-DDTHH:MM:SS，收到: {s}")


def main():
    ap = argparse.ArgumentParser()
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--app", help=".app 目录")
    src.add_argument("--ipa", help=".ipa / .tipa（内部含 Payload/*.app）")
    ap.add_argument("--out", required=True, help="输出 .tipa 路径")
    ap.add_argument("--stamp", help="固定全部条目时间戳（可复现构建）")
    a = ap.parse_args()

    entries = collect_app(a.app) if a.app else collect_archive(a.ipa)
    if not entries:
        sys.exit("没有收集到任何文件，检查输入是不是 .app 或含 Payload/ 的包")

    stamp = parse_stamp(a.stamp) if a.stamp else time.localtime()[:6]
    with zipfile.ZipFile(a.out, "w", zipfile.ZIP_DEFLATED, allowZip64=False) as z:
        for arcname, data, mode in entries:
            z.writestr(_zi(arcname, mode, stamp), data,
                       compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)

    with zipfile.ZipFile(a.out) as z:
        bad = z.testzip()
        n = len(z.infolist())
    print(f"tipa -> {a.out}")
    print(f"       {os.path.getsize(a.out)} bytes | entries={n} | testzip={bad} | stamp={stamp}")
    if bad:
        sys.exit(1)


if __name__ == "__main__":
    main()
