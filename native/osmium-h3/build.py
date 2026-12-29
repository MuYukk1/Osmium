import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys

root = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument("platform", choices=("windows", "linux", "macos", "iphoneos", "iphonesimulator", "android", "ohos"))
parser.add_argument("arch")
parser.add_argument("output", type=Path)
parser.add_argument("--ndk", type=Path)
args = parser.parse_args()
env = os.environ.copy()
env["PATH"] = str(Path.home() / ".cargo" / "bin") + os.pathsep + env["PATH"]
output = args.output.resolve()
target_dir = Path(env.get("CARGO_TARGET_DIR", output.parent / "cargo")).resolve()
cargo = shutil.which("cargo", path=env["PATH"])
if not cargo:
    sys.exit("Install Rust with rustup to build the HTTP/3 runtime")
rustup = shutil.which("rustup", path=env["PATH"])
windows = sys.platform == "win32"
suffix = ".exe" if windows else ""
dest = args.platform
ios = dest in ("iphoneos", "iphonesimulator")
if ios and rustup:
    cargo = subprocess.check_output([rustup, "which", "cargo"], text=True, env=env).strip()
    env["RUSTC"] = subprocess.check_output([rustup, "which", "rustc"], text=True, env=env).strip()
    env["PATH"] = str(Path(cargo).parent) + os.pathsep + env["PATH"]
aliases = {"arm64": "aarch64", "arm64-v8a": "aarch64", "x64": "x86_64", "amd64": "x86_64"}
targets = {
    "windows": "pc-windows-msvc",
    "linux": "unknown-linux-gnu",
    "macos": "apple-darwin",
    "iphoneos": "apple-ios",
    "iphonesimulator": "apple-ios",
    "android": "linux-android",
    "ohos": "unknown-linux-ohos",
}
files = []
for name in args.arch.split():
    arch = aliases.get(name.lower(), name.lower())
    if arch not in ("x86_64", "aarch64"):
        sys.exit(f"Unsupported architecture {name}")
    target = f"{arch}-{targets[dest]}"
    if dest == "iphonesimulator" and arch == "aarch64":
        target += "-sim"
    if rustup:
        available = subprocess.check_output([rustup, "target", "list", "--installed"], text=True, env=env)
        if target not in available.splitlines():
            subprocess.run([rustup, "target", "add", target], env=env, check=True)
    if ios:
        rustc = env.get("RUSTC") or "rustc"
        libdir = subprocess.check_output([rustc, "--target", target, "--print", "target-libdir"],
                                         text=True, env=env).strip()
        if not libdir or not any(Path(libdir).glob("libcore-*.rlib")):
            sys.exit(f"Missing Rust standard library for {target} in {libdir}")
    target_id = target.replace("-", "_")
    if dest in ("android", "ohos"):
        if dest == "android":
            host = "windows" if windows else "darwin" if sys.platform == "darwin" else "linux"
            tool = args.ndk / "toolchains" / "llvm" / "prebuilt" / (host + "-x86_64") / "bin"
            cc = tool / (target + "26-clang" + (".cmd" if windows else ""))
        else:
            sdk = args.ndk or Path(env["OHOS_SDK_HOME"]) / "native"
            tool = sdk / "llvm" / "bin"
            cc = tool / (target + "-clang")
            if windows:
                cc = tool / "clang.exe"
                sysroot = str(sdk / "sysroot").replace("\\", "/")
                cpu = arch + "-linux-ohos"
                env["CC_SHELL_ESCAPED_FLAGS"] = "1"
                env["CFLAGS_" + target_id] = f'--target={cpu} --sysroot="{sysroot}" -D__MUSL__'
                env["CARGO_ENCODED_RUSTFLAGS"] = "\x1f".join((
                    "-C", f"link-arg=--target={cpu}", "-C", f"link-arg=--sysroot={sysroot}"
                ))
        env["CC_" + target_id] = str(cc)
        env["AR_" + target_id] = str(tool / ("llvm-ar" + suffix))
        env["CARGO_TARGET_" + target_id.upper() + "_LINKER"] = str(cc)
    subprocess.run([cargo, "build", "--manifest-path", str(root / "Cargo.toml"), "--locked",
                    "--target-dir", str(target_dir), "--release", "--target", target], check=True, env=env)
    files.append(target_dir / target / "release" / output.name)

output.parent.mkdir(parents=True, exist_ok=True)
if len(files) == 1:
    if not output.exists() or files[0].stat().st_mtime_ns != output.stat().st_mtime_ns:
        shutil.copy2(files[0], output)
else:
    subprocess.run(["xcrun", "lipo", "-create", *files, "-output", str(output)], check=True)
