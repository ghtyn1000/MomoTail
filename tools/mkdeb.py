#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
mkdeb.py —— 纯 Python 的 .deb 打包器（Windows 可直接跑，不需要 dpkg-deb）

用途：在任意平台上把已经编译好的 MomoTail.dylib 打成一个可以直接
      导入越狱设备安装的 deb 包。

用法：
    python tools/mkdeb.py --dylib build/MomoTail.dylib
    python tools/mkdeb.py --dylib build/MomoTail.dylib --rootless
    python tools/mkdeb.py --self-test          # 自检：造假 dylib 验证打包链路

产物：
    dist/com.momotail_<version>_iphoneos-arm64.deb
"""

import argparse
import gzip
import io
import os
import struct
import sys
import tarfile
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

CONTROL_TEMPLATE = """Package: com.momotail
Name: MomoTail
Version: {version}
Architecture: iphoneos-arm64
Depends: mobilesubstrate
Description: Momo chat tail injector (probe + config driven)
Maintainer: YG
Author: YG
Section: Tweaks
Installed-Size: {size}
"""

POSTINST = """#!/bin/bash
chown mobile:mobile /var/mobile/Library/Preferences/com.momotail.plist 2>/dev/null
chmod 0644 /var/mobile/Library/Preferences/com.momotail.plist 2>/dev/null
echo "[MomoTail] installed"
echo "[MomoTail] config: /var/mobile/Library/Preferences/com.momotail.plist"
echo "[MomoTail] next: killall -9 Momo, then watch: idevicesyslog | grep MomoTail"
exit 0
"""


# ---------------------------------------------------------------- ar 写入

def _ar_member(name: str, data: bytes, mode: int = 0o100644) -> bytes:
    """构造一个 GNU ar 成员（dpkg 接受这种格式）"""
    # 名字字段固定 16 字节，空格补齐；GNU 约定以 / 结尾，调用方已带上
    name_field = name.ljust(16)[:16].encode("ascii")
    header = b"".join([
        name_field,
        str(int(time.time())).ljust(12).encode("ascii"),
        b"0".ljust(6),                     # uid
        b"0".ljust(6),                     # gid
        oct(mode).lstrip("0o").ljust(8).encode("ascii"),
        str(len(data)).ljust(10).encode("ascii"),
        b"`\n",
    ])
    assert len(header) == 60, len(header)
    pad = b"\n" if len(data) % 2 else b""
    return header + data + pad


def write_deb(path: str, control_tgz: bytes, data_tgz: bytes) -> None:
    with open(path, "wb") as f:
        f.write(b"!<arch>\n")
        f.write(_ar_member("debian-binary/", b"2.0\n"))
        f.write(_ar_member("control.tar.gz/", control_tgz))
        f.write(_ar_member("data.tar.gz/", data_tgz))


# ---------------------------------------------------------------- tar 写入

def _add_bytes(tar: tarfile.TarFile, arcname: str, data: bytes, mode: int = 0o644) -> None:
    ti = tarfile.TarInfo(name=arcname)
    ti.size = len(data)
    ti.mode = mode
    ti.mtime = int(time.time())
    ti.uid = 0
    ti.gid = 0
    ti.uname = "root"
    ti.gname = "root"
    tar.addfile(ti, io.BytesIO(data))


def build_control_tgz(version: str, installed_size: int) -> bytes:
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz", format=tarfile.GNU_FORMAT) as tar:
        ctrl = CONTROL_TEMPLATE.format(version=version, size=installed_size).encode("utf-8")
        _add_bytes(tar, "./control", ctrl, 0o644)
        _add_bytes(tar, "./postinst", POSTINST.encode("utf-8"), 0o755)
    return buf.getvalue()


def build_data_tgz(dylib_path: str, config_path: str, rootless: bool,
                   dylib_name: str = "MomoTail") -> bytes:
    dylib = open(dylib_path, "rb").read()
    cfg = open(config_path, "rb").read() if os.path.exists(config_path) else b""

    filter_plist = (
        '{\n    Filter = {\n        Bundles = (\n            "com.immomo.momo"\n'
        '        );\n    };\n}\n'
    ).encode("utf-8")

    if rootless:
        libdir = "./var/jb/Library/MobileSubstrate/DynamicLibraries"
    else:
        libdir = "./Library/MobileSubstrate/DynamicLibraries"

    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz", format=tarfile.GNU_FORMAT) as tar:
        _add_bytes(tar, f"{libdir}/{dylib_name}.dylib", dylib, 0o755)
        _add_bytes(tar, f"{libdir}/{dylib_name}.plist", filter_plist, 0o644)
        if cfg:
            _add_bytes(tar,
                       "./var/mobile/Library/Preferences/com.momotail.plist",
                       cfg, 0o644)
    return buf.getvalue()


# ---------------------------------------------------------------- 自检

def _read_ar(path: str):
    """极简 ar 解析，用于自检"""
    out = []
    with open(path, "rb") as f:
        assert f.read(8) == b"!<arch>\n", "bad ar magic"
        while True:
            header = f.read(60)
            if len(header) < 60:
                break
            name = header[0:16].decode("ascii").strip().rstrip("/")
            size = int(header[48:58].decode("ascii").strip())
            data = f.read(size)
            if size % 2:
                f.read(1)
            out.append((name, data))
    return out


def self_test(version: str = "0.1.0") -> int:
    print("[*] self-test: 生成假 dylib 并验证打包链路")
    tmp = tempfile.mkdtemp(prefix="momotail_selftest_")
    fake = os.path.join(tmp, "MomoTail.dylib")
    with open(fake, "wb") as f:
        f.write(b"\xcf\xfa\xed\xfe" + b"FAKE-MACHO" + b"\x00" * 64)

    cfg = os.path.join(ROOT, "layout", "var", "mobile", "Library",
                       "Preferences", "com.momotail.plist")
    ctrl = build_control_tgz(version, 128)
    data = build_data_tgz(fake, cfg, rootless=False)
    out = os.path.join(tmp, f"com.momotail_{version}_iphoneos-arm64.deb")
    write_deb(out, ctrl, data)

    members = _read_ar(out)
    names = [n for n, _ in members]
    print("    ar members:", names)
    assert names == ["debian-binary", "control.tar.gz", "data.tar.gz"], names

    # control.tar.gz 内容
    with tarfile.open(fileobj=io.BytesIO(members[1][1]), mode="r:gz") as t:
        cnames = t.getnames()
        ctrl_txt = t.extractfile("./control").read().decode("utf-8")
    print("    control entries:", cnames)
    assert "./control" in cnames and "./postinst" in cnames

    with tarfile.open(fileobj=io.BytesIO(members[2][1]), mode="r:gz") as t:
        dnames = t.getnames()
    print("    data entries:", dnames)
    assert any(n.endswith("MomoTail.dylib") for n in dnames)
    assert any(n.endswith("com.momotail.plist") for n in dnames)

    size = os.path.getsize(out)
    print(f"    deb size: {size} bytes")
    print("[+] self-test passed: deb 结构可被 dpkg 解析")
    print("    control 内容:")
    for line in ctrl_txt.strip().splitlines():
        print("      " + line)
    return 0


# ---------------------------------------------------------------- main

def main() -> int:
    ap = argparse.ArgumentParser(description="Pack MomoTail.dylib into a .deb")
    ap.add_argument("--dylib", help="编译好的 MomoTail.dylib 路径")
    ap.add_argument("--version", default="0.1.0")
    ap.add_argument("--out", default=os.path.join(ROOT, "dist"))
    ap.add_argument("--rootless", action="store_true",
                    help="无根越狱布局（装到 /var/jb 下）")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        return self_test(args.version)

    if not args.dylib:
        print("[!] 需要 --dylib，或使用 --self-test", file=sys.stderr)
        return 2

    dylib = os.path.abspath(args.dylib)
    if not os.path.exists(dylib):
        print(f"[!] 找不到 dylib: {dylib}", file=sys.stderr)
        return 2

    head = open(dylib, "rb").read(4)
    if head not in (b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe"):
        print(f"[!] 这不像 Mach-O 文件，前 4 字节 = {head.hex()}", file=sys.stderr)
        print("    iOS 上必须是 arm64 的 Mach-O dylib。", file=sys.stderr)
        return 3

    cfg = os.path.join(ROOT, "layout", "var", "mobile", "Library",
                       "Preferences", "com.momotail.plist")
    installed_size = max(1, os.path.getsize(dylib) // 1024)

    ctrl = build_control_tgz(args.version, installed_size)
    data = build_data_tgz(dylib, cfg, args.rootless)

    os.makedirs(args.out, exist_ok=True)
    out = os.path.join(args.out,
                       f"com.momotail_{args.version}_iphoneos-arm64.deb")
    write_deb(out, ctrl, data)

    print(f"[+] 产出: {out}")
    print(f"    大小: {os.path.getsize(out)} bytes")
    print(f"    布局: {'rootless (/var/jb)' if args.rootless else 'rootful'}")
    print("    安装: Filza 点开 / Sileo / dpkg -i")
    return 0


if __name__ == "__main__":
    sys.exit(main())
