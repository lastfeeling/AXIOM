#!/usr/bin/env python3
"""Applies AXIOM's native Tsubasa (Wire-310) outbound overlay onto a cloned sing-box source tree."""

import os
import re
import shutil
import sys


def replace_once(path: str, old: str, new: str) -> None:
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()
    if new in text:
        return
    if old not in text:
        raise RuntimeError(f"Expected anchor not found in {path}: {old!r}")
    text = text.replace(old, new, 1)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def main() -> None:
    if len(sys.argv) < 3:
        raise SystemExit("Usage: patch_singbox_tsubasa.py <singbox_dir> <tsubasa_rel_path>")

    sb_dir = os.path.abspath(sys.argv[1])
    tsubasa_rel = sys.argv[2].replace("\\", "/")
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    overlay_dir = os.path.join(repo_root, "native", "singbox_tsubasa")

    for root, _, files in os.walk(overlay_dir):
        for name in files:
            src = os.path.join(root, name)
            rel = os.path.relpath(src, overlay_dir)
            dst = os.path.join(sb_dir, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)

    proxy_go = os.path.join(sb_dir, "constant", "proxy.go")
    replace_once(
        proxy_go,
        '\tTypeHysteria2          = "hysteria2"',
        '\tTypeHysteria2          = "hysteria2"\n\tTypeTsubasa            = "tsubasa"',
    )
    replace_once(
        proxy_go,
        '\tcase TypeHysteria2:\n\t\treturn "Hysteria2"',
        '\tcase TypeHysteria2:\n\t\treturn "Hysteria2"\n\tcase TypeTsubasa:\n\t\treturn "Tsubasa"',
    )

    registry_go = os.path.join(sb_dir, "include", "registry.go")
    replace_once(
        registry_go,
        "\tregisterQUICOutbounds(registry)",
        "\tregisterQUICOutbounds(registry)\n\tregisterTsubasaOutbound(registry)",
    )

    libbox_go = os.path.join(sb_dir, "cmd", "internal", "build_libbox", "main.go")
    replace_once(
        libbox_go,
        'build_shared.LinkerFlags(currentTag, false)',
        'build_shared.LinkerFlags(currentTag+"-tsubasa", false)',
    )
    replace_once(
        libbox_go,
        'sharedTags = append(sharedTags, "with_gvisor"',
        'sharedTags = append(sharedTags, "with_tsubasa", "with_gvisor"',
    )

    gomod_path = os.path.join(sb_dir, "go.mod")
    with open(gomod_path, "r", encoding="utf-8") as f:
        gomod = f.read()
    gomod = re.sub(r"^go\s+\d+\.\d+(?:\.\d+)?", "go 1.27.3", gomod, count=1, flags=re.MULTILINE)
    if "github.com/AFK-in-RL/tsubasa" not in gomod:
        gomod = gomod.replace(
            "require (",
            f"replace github.com/AFK-in-RL/tsubasa => {tsubasa_rel}\n\nrequire (\n\tgithub.com/AFK-in-RL/tsubasa v0.0.0",
            1,
        )
    with open(gomod_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(gomod)

    print(f"Patched sing-box at {sb_dir} with native Tsubasa outbound (-> {tsubasa_rel})")


if __name__ == "__main__":
    main()
