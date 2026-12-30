#!/usr/bin/env python3
"""Cross-compiles `native/axiom_core` (`libaxiom_core.so`) for Android ABIs via Android NDK LLVM."""

from __future__ import annotations

import argparse
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path

ABI_MAP = {
    "arm64-v8a": ("aarch64-linux-android", "aarch64-linux-android24-clang"),
    "armeabi-v7a": ("armv7-linux-androideabi", "armv7a-linux-androideabi24-clang"),
    "x86_64": ("x86_64-linux-android", "x86_64-linux-android24-clang"),
}


def resolve_cargo_and_rustup(env: dict[str, str]) -> tuple[str, str]:
    candidates = [
        Path(env.get("CARGO_HOME", "")) / "bin" if env.get("CARGO_HOME") else None,
        Path.home() / ".cargo" / "bin",
        Path("D:/Rust/.cargo/bin"),
    ]
    exe_ext = ".exe" if os.name == "nt" else ""
    for bin_dir in candidates:
        if bin_dir and (bin_dir / f"cargo{exe_ext}").is_file():
            if str(bin_dir).lower().startswith("d:\\rust") or str(bin_dir).lower().startswith("d:/rust"):
                env.setdefault("CARGO_HOME", "D:\\Rust\\.cargo")
                env.setdefault("RUSTUP_HOME", "D:\\Rust\\.rustup")
            path_parts = [p for p in env.get("PATH", "").split(os.pathsep) if p]
            if os.name == "nt":
                rustup_home = Path(env.get("RUSTUP_HOME", str(Path.home() / ".rustup")))
                rust_mingw = (
                    rustup_home
                    / "toolchains"
                    / "stable-x86_64-pc-windows-gnu"
                    / "lib"
                    / "rustlib"
                    / "x86_64-pc-windows-gnu"
                    / "bin"
                )
                if rust_mingw.is_dir():
                    path_parts = [
                        p for p in path_parts if "mingw" not in p.lower() and "strawberry" not in p.lower()
                    ]
                    path_parts = [str(rust_mingw), str(rust_mingw / "self-contained"), *path_parts]
            env["PATH"] = os.pathsep.join([str(bin_dir), *path_parts])
            return str(bin_dir / f"cargo{exe_ext}"), str(bin_dir / f"rustup{exe_ext}")

    cargo = shutil.which("cargo")
    rustup = shutil.which("rustup")
    if not cargo or not rustup:
        raise RuntimeError("Rust cargo/rustup not found on PATH.")
    return cargo, rustup


def resolve_ndk_dir(repo_root: Path, explicit_ndk: str | None) -> Path:
    if explicit_ndk and Path(explicit_ndk).is_dir():
        return Path(explicit_ndk)
    for var in ("ANDROID_NDK_HOME", "ANDROID_NDK_ROOT", "NDK_HOME"):
        val = os.environ.get(var, "").strip()
        if val and Path(val).is_dir():
            return Path(val)

    sdk_candidates: list[Path] = []
    for var in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        val = os.environ.get(var, "").strip()
        if val:
            sdk_candidates.append(Path(val))

    local_props = repo_root / "android" / "local.properties"
    if local_props.is_file():
        for line in local_props.read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.strip().startswith("sdk.dir="):
                raw = line.split("=", 1)[1].strip().replace("\\\\", "\\").replace("\\:", ":")
                sdk_candidates.append(Path(raw))

    for sdk in sdk_candidates:
        ndk_parent = sdk / "ndk"
        if ndk_parent.is_dir():
            versions = sorted([p for p in ndk_parent.iterdir() if p.is_dir()])
            if versions:
                return versions[-1]
        ndk_bundle = sdk / "ndk-bundle"
        if ndk_bundle.is_dir():
            return ndk_bundle

    raise RuntimeError("Android NDK directory not found. Set ANDROID_NDK_HOME or sdk.dir.")


def resolve_llvm_bin(ndk_dir: Path) -> Path:
    prebuilt = ndk_dir / "toolchains" / "llvm" / "prebuilt"
    sys_name = platform.system().lower()
    if sys_name.startswith("win"):
        host_tags = ["windows-x86_64"]
    elif sys_name == "darwin":
        host_tags = ["darwin-x86_64", "darwin-aarch64"]
    else:
        host_tags = ["linux-x86_64"]

    for tag in host_tags:
        b = prebuilt / tag / "bin"
        if b.is_dir():
            return b
    if prebuilt.is_dir():
        for sub in prebuilt.iterdir():
            if (sub / "bin").is_dir():
                return sub / "bin"
    raise RuntimeError(f"NDK LLVM prebuilt bin directory not found under {ndk_dir}")


def find_tool(llvm_bin: Path, base_name: str) -> Path:
    for suffix in (".cmd", ".exe", ""):
        cand = llvm_bin / f"{base_name}{suffix}"
        if cand.is_file():
            return cand
    raise RuntimeError(f"NDK compiler tool {base_name} not found in {llvm_bin}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--abis", default="arm64-v8a", help="Comma-separated Android ABIs")
    parser.add_argument("--ndk", default=None, help="Optional explicit Android NDK path")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    native_dir = repo_root / "native"
    jni_root = repo_root / "android" / "app" / "src" / "main" / "jniLibs"

    env = os.environ.copy()
    cargo, rustup = resolve_cargo_and_rustup(env)
    ndk_dir = resolve_ndk_dir(repo_root, args.ndk)
    llvm_bin = resolve_llvm_bin(ndk_dir)
    llvm_ar = find_tool(llvm_bin, "llvm-ar")

    installed_out = subprocess.check_output([rustup, "target", "list", "--installed"], env=env, text=True)
    installed_targets = {line.strip() for line in installed_out.splitlines() if line.strip()}

    abis = [a.strip() for a in args.abis.split(",") if a.strip()]
    for abi in abis:
        if abi not in ABI_MAP:
            raise RuntimeError(f"Unsupported Android ABI: {abi}")
        triple, clang_name = ABI_MAP[abi]
        if triple not in installed_targets:
            print(f"[axiom_core] Installing Rust target {triple}...")
            subprocess.check_call([rustup, "target", "add", triple], env=env)
            installed_targets.add(triple)

        clang = find_tool(llvm_bin, clang_name)
        env_key_upper = triple.upper().replace("-", "_")
        env_key_lower = triple.replace("-", "_")
        build_env = env.copy()
        build_env[f"CARGO_TARGET_{env_key_upper}_LINKER"] = str(clang)
        build_env[f"CC_{env_key_lower}"] = str(clang)
        build_env[f"AR_{env_key_lower}"] = str(llvm_ar)

        print(f"[axiom_core] Building {abi} ({triple}) using {clang.name}...")
        subprocess.check_call(
            [cargo, "build", "--release", "-p", "axiom_core", "--target", triple],
            cwd=str(native_dir),
            env=build_env,
        )

        built_so = native_dir / "target" / triple / "release" / "libaxiom_core.so"
        if not built_so.is_file():
            raise RuntimeError(f"Expected {built_so} was not produced")

        out_dir = jni_root / abi
        out_dir.mkdir(parents=True, exist_ok=True)
        dest_so = out_dir / "libaxiom_core.so"
        shutil.copy2(built_so, dest_so)
        print(f"[axiom_core] Packaged {dest_so} ({dest_so.stat().st_size} bytes)")

    return 0


if __name__ == "__main__":
    sys.exit(main())
