#!/usr/bin/env python3
"""Run the same native CLI smoke test on POSIX or Windows (Python 3)."""
import argparse
import pathlib
import struct
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=pathlib.Path)
    args = parser.parse_args()
    binary = str(args.binary.resolve())

    def run(*argv, cwd=None, require_output=True):
        result = subprocess.run(
            [binary, *argv], cwd=cwd, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, timeout=120,
        )
        assert result.returncode == 0, (argv, result.returncode, result.stderr)
        if require_output:
            assert result.stdout, (argv, "empty output")
        return result.stdout

    default = run("--no-config", "--no-color")
    for label in (b"OS:", b"CPU:", b"Memory:"):
        assert label in default, (label, default)
    run("--modules", "os,kernel,cpu,local-ip", "--no-config", "--no-color")
    cpu = run("--cpu", "--no-config", "--no-color")
    for label in (b"Vendor:", b"Model:", b"Arch:"):
        assert label in cpu, (label, cpu)
    run("--gpu", "--no-config", "--no-color")
    run("--perf", "--no-config", "--no-color")
    run("--qr=CLAIR", "--no-config", "--no-color")
    with tempfile.TemporaryDirectory(prefix="shitfetch-smoke-") as tmp:
        path = pathlib.Path(tmp) / "card.png"
        run("--color", "--no-config", "--save", str(path), require_output=False)
        data = path.read_bytes()
        assert data[:8] == b"\x89PNG\r\n\x1a\n" and data[12:16] == b"IHDR"
        width, height = struct.unpack(">II", data[16:24])
        assert width > 200 and height > 100, (width, height)
        img = run("--image", str(path), "--image-protocol", "kitty", "--no-config")
        assert b"_Ga=T,f=100" in img, img[:200]
    print("Native smoke checks passed (detection, CPU/GPU, timing, QR, PNG round-trip).")


if __name__ == "__main__":
    main()
