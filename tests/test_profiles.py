from pathlib import Path
import unittest
from scripts.configcheck import parse

ROOT = Path(__file__).resolve().parents[1]


def profile(name):
    return parse((ROOT / "configs" / (name + ".fragment")).read_text())


class Profiles(unittest.TestCase):
    def test_single_switch(self):
        core = profile("core")
        bridge = profile("isolation")
        self.assertEqual(core.pop("CONFIG_BRIDGE_NETFILTER"), "n")
        self.assertEqual(bridge.pop("CONFIG_BRIDGE_NETFILTER"), "y")
        self.assertEqual(core, bridge)

    def test_required_target_options(self):
        d = profile("docker")
        for key in ("CGROUP_PIDS", "CGROUP_DEVICE", "CFS_BANDWIDTH", "NF_TABLES",
                    "BRIDGE_NETFILTER", "VETH", "IP_VS", "OVERLAY_FS", "WIREGUARD", "TUN"):
            self.assertEqual(d["CONFIG_" + key], "y")
        self.assertEqual(d["CONFIG_IP6_NF_NAT"], "n")
