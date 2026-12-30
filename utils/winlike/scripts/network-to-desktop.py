#!/usr/bin/env python3
"""network-to-desktop.py: gives the network cards of the Debian installer to NetworkManager.

Why:   the installer writes the network card into /etc/network/interfaces. The
       desktop then cannot show or change that connection.
Where: setup.sh starts it, as root. It has no effect until the next start of the
       computer, so the connection stays. A second run changes nothing.
What:  it takes only cards with plain DHCP, and Wi-Fi with one password. It leaves
       each other card alone, and tells its name.

Usage: network-to-desktop.py [--root DIR]     (DIR is for the tests)
"""
import argparse
import os
import shutil
import sys
import uuid
from pathlib import Path

START = ("auto", "allow-", "iface", "mapping", "source", "source-directory", "no-auto-down", "no-scripts", "rename")
PLAIN = {("inet", "dhcp"), ("inet6", "auto"), ("inet6", "dhcp")}
WIFI = {"wpa-ssid", "wpa-psk"}


def stanzas(text: str) -> list[list[str]]:
    """The lines in groups. A group starts at a keyword, and has the lines up to the next one."""
    groups: list[list[str]] = [[]]
    for line in text.splitlines(keepends=True):
        word = (line.split() or [""])[0]
        # A comment is its own group. main() removes it with the lines directly below it.
        if word.startswith(START) or word.startswith("#") or not word:
            groups.append([])
        groups[-1].append(line)
    return [g for g in groups if g]


def options(group: list[str]) -> dict[str, str]:
    lines = [x.strip() for x in group[1:] if x.strip() and not x.strip().startswith("#")]
    return {key: value.strip() for key, _, value in (x.partition(" ") for x in lines)}


def wifi_file(card: str, wifi: dict[str, str]) -> str:
    """A connection of NetworkManager. The number depends on the name, so a second run makes the same file."""
    def escape(text: str) -> str:
        text = text.replace("\\", "\\\\")
        return "\\s" + text[1:] if text.startswith(" ") else text

    ssid = ";".join(str(b) for b in wifi["wpa-ssid"].encode()) + ";"
    text = f"[connection]\nid={escape(wifi['wpa-ssid'])}\nuuid={uuid.uuid5(uuid.NAMESPACE_DNS, card + wifi['wpa-ssid'])}\ntype=wifi\n\n"
    text += f"[wifi]\nmode=infrastructure\nssid={ssid}\n\n"
    if "wpa-psk" in wifi:
        text += f"[wifi-security]\nkey-mgmt=wpa-psk\npsk={escape(wifi['wpa-psk'])}\n\n"
    return text + "[ipv4]\nmethod=auto\n\n[ipv6]\nmethod=auto\n"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path("/"))
    root = parser.parse_args().root
    main_file = root / "etc/network/interfaces"
    if not main_file.is_file():
        return
    folder = root / "etc/network/interfaces.d"
    files = [main_file, *sorted(p for p in folder.glob("*") if p.is_file())]
    parts = {f: stanzas(f.read_text()) for f in files}

    cards: dict[str, list[list[str]]] = {}
    for group in (g for groups in parts.values() for g in groups):
        words = group[0].split()
        if words and words[0] == "iface" and len(words) > 1 and words[1] != "lo":
            cards.setdefault(words[1], []).append(group)
    everything = [word for groups in parts.values() for g in groups for line in g for word in line.split()]

    ours: dict[str, dict[str, str]] = {}
    for card, groups in cards.items():
        found: dict[str, str] = {}
        for g in groups:
            found |= options(g)
        plain = all(tuple(g[0].split()[2:]) in PLAIN for g in groups) and any(g[0].split()[2:] == ["inet", "dhcp"] for g in groups)
        # A name in a different place is, for example, the port of a bridge.
        names = sum(len([w for w in g[0].split()[1:2] if w == card]) for g in groups)
        starts = sum(line.split().count(card) for gs in parts.values() for g in gs for line in g if line.startswith(("auto ", "allow-")))
        if plain and set(found) <= WIFI and ("wpa-psk" not in found or "wpa-ssid" in found) and everything.count(card) == names + starts:
            ours[card] = found
        else:
            print(f"the network card {card} has its own settings in /etc/network/interfaces, so the desktop does not control it", file=sys.stderr)

    if not ours:
        return
    for card, wifi in ours.items():
        if "wpa-ssid" not in wifi:
            continue
        to = root / "etc/NetworkManager/system-connections" / f"winlike-{card}.nmconnection"
        to.parent.mkdir(parents=True, exist_ok=True)
        # NetworkManager ignores a file that others can read.
        with os.fdopen(os.open(to, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
            f.write(wifi_file(card, wifi))
    for file, groups in parts.items():
        new, comment = "", ""
        for g in groups:
            words = g[0].split()
            if words and words[0].startswith("#"):
                comment += "".join(g)
                continue
            above, comment = comment, ""
            if words and words[0] == "iface" and words[1:2] and words[1] in ours:
                continue
            if words and (words[0] == "auto" or words[0].startswith("allow-")):
                rest = [w for w in words[1:] if w not in ours]
                if not rest:
                    continue
                if rest != words[1:]:
                    g = [" ".join([words[0], *rest]) + "\n", *g[1:]]
            new += above + "".join(g)
        new += comment
        if new != file.read_text():
            backup = root / "etc/network" / f"{file.name}.before-winlike"  # not in interfaces.d: ifupdown reads that folder
            if not backup.exists():
                shutil.copy2(file, backup)
            temporary = file.parent.parent / f".{file.name}.winlike"
            shutil.copy2(file, temporary)
            temporary.write_text(new)
            temporary.replace(file)
    for card in ours:
        print(f"the desktop controls the network card {card} after a restart")


if __name__ == "__main__":
    main()
