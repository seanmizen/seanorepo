"""Tests of network-to-desktop.py. Run: python3 -m unittest discover -s utils/winlike/scripts/tests"""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

PROGRAM = Path(__file__).parent.parent / "network-to-desktop.py"
HEAD = "# This file describes the network interfaces\n\nsource /etc/network/interfaces.d/*\n\n# The loopback network interface\nauto lo\niface lo inet loopback\n\n"
CABLE = "# The primary network interface\nallow-hotplug enp0s3\niface enp0s3 inet dhcp\n# This is an autoconfigured IPv6 interface\niface enp0s3 inet6 auto\n"


class Network(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        (self.root / "etc/network/interfaces.d").mkdir(parents=True)
        self.file = self.root / "etc/network/interfaces"

    def run_on(self, text):
        self.file.write_text(text)
        return self.again()

    def again(self):
        return subprocess.run([sys.executable, PROGRAM, "--root", self.root], capture_output=True, text=True, check=True)

    def left_alone(self, text, card):
        result = self.run_on(text)
        self.assertEqual((self.file.read_text(), result.stdout), (text, ""))
        self.assertIn(card, result.stderr)
        self.assertFalse((self.root / "etc/network/interfaces.before-winlike").exists())

    def test_cable_of_the_installer(self):
        result = self.run_on(HEAD + CABLE)
        self.assertIn("enp0s3 after a restart", result.stdout)
        text = self.file.read_text()
        self.assertNotIn("enp0s3", text)
        self.assertIn("auto lo\niface lo inet loopback\n", text)
        self.assertIn("source /etc/network/interfaces.d/*", text)
        self.assertEqual((self.root / "etc/network/interfaces.before-winlike").read_text(), HEAD + CABLE)
        second = self.again()
        self.assertEqual((second.stdout, second.stderr, self.file.read_text()), ("", "", text))

    def test_wifi_of_the_installer(self):
        self.run_on(HEAD + "allow-hotplug wlp2s0\niface wlp2s0 inet dhcp\n\twpa-ssid My  net; é\n\twpa-psk  a\\b #1\n")
        made = self.root / "etc/NetworkManager/system-connections/winlike-wlp2s0.nmconnection"
        self.assertEqual(made.stat().st_mode & 0o777, 0o600)
        text = made.read_text()
        self.assertIn("ssid=" + "".join(f"{b};" for b in "My  net; é".encode()) + "\n", text)
        self.assertIn("psk=a\\\\b #1\n", text)
        self.assertNotIn("wlp2s0", self.file.read_text())

    def test_wifi_without_password(self):
        self.run_on(HEAD + "iface wlp2s0 inet dhcp\n\twpa-ssid cafe\n")
        self.assertNotIn("security", (self.root / "etc/NetworkManager/system-connections/winlike-wlp2s0.nmconnection").read_text())

    def test_other_settings_stay(self):
        for name, text in {
            "address": "auto eth0\niface eth0 inet static\n\taddress 192.0.2.5/24\n",
            "extra option": "iface eth0 inet dhcp\n\tmtu 9000\n",
            "command": "iface eth0 inet dhcp\n\tup touch /x\n",
            "only IPv6": "iface eth0 inet6 auto\n",
            "other login": "iface eth0 inet dhcp\n\twpa-conf /etc/wpa.conf\n",
        }.items():
            with self.subTest(name):
                self.left_alone(HEAD + text, "eth0")

    def test_port_of_a_bridge(self):
        self.left_alone(HEAD + "iface eth0 inet dhcp\n\niface br0 inet dhcp\n\tbridge_ports eth0\n", "eth0")

    def test_one_of_two(self):
        self.run_on(HEAD + "auto lo eth0 eth1\niface eth0 inet dhcp\niface eth1 inet static\n\taddress 192.0.2.5/24\n")
        text = self.file.read_text()
        self.assertIn("auto lo eth1\n", text)
        self.assertNotIn("eth0", text)
        self.assertIn("iface eth1 inet static\n\taddress 192.0.2.5/24\n", text)

    def test_file_in_the_folder(self):
        extra = self.root / "etc/network/interfaces.d/card"
        extra.write_text("allow-hotplug eth0\niface eth0 inet dhcp\n")
        self.run_on(HEAD)
        self.assertEqual(extra.read_text(), "")
        self.assertEqual([p.name for p in extra.parent.iterdir()], ["card"])
        self.assertTrue((self.root / "etc/network/card.before-winlike").exists())

    def test_no_file(self):
        self.assertEqual(self.again().stdout, "")


if __name__ == "__main__":
    unittest.main()
