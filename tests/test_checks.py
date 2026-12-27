import struct
import unittest
from pathlib import Path
from scripts import configcheck, layout, modules

ROOT = Path(__file__).resolve().parents[1]


class ConfigTests(unittest.TestCase):
    def test_profiles(self):
        for file in (ROOT / "configs").glob("*.fragment"):
            settings = configcheck.parse(file.read_text())
            for key in ("KSU", "MODVERSIONS", "SECURITY_SELINUX",
                        "PID_NS", "IPC_NS", "POSIX_MQUEUE", "KVM" if file.stem == "docker" else "TUN"):
                self.assertEqual(settings["CONFIG_" + key], "y")
            expected_sig_protect = "n" if file.stem == "core-device" else "y"
            self.assertEqual(settings["CONFIG_MODULE_SIG_PROTECT"], expected_sig_protect)
            self.assertEqual(settings["CONFIG_SYSVIPC"], "n")

    def test_duplicate(self):
        with self.assertRaises(ValueError):
            configcheck.parse("CONFIG_X=y\n# CONFIG_X is not set\n")

    def test_missing_not_disabled(self):
        self.assertEqual(configcheck.check("# CONFIG_X is not set", "CONFIG_Y=y"),
                         {"CONFIG_X": ("n", None)})

    def test_lost_dependency(self):
        self.assertIn("CONFIG_IPC_NS", configcheck.check("CONFIG_IPC_NS=y", "CONFIG_NET=y"))


class ModuleTests(unittest.TestCase):
    def test_not_elf(self):
        with self.assertRaises(ValueError):
            list(modules.sections(bytes(128)))

    def test_provider_and_collision(self):
        report = modules.check({"bar": 44}, {"bar": {"x.ko"}}, {"bar": {44: {"y.ko"}}})
        self.assertIn("bar", report["overlap"])
        self.assertFalse(report["missing"])

    def test_imports(self):
        report = modules.check({"a": 9, "b": 10}, {}, {
            "a": {9: {"a.ko"}}, "b": {2: {"b.ko"}}, "absent": {4: {"c.ko"}}})
        self.assertEqual(list(report["mismatch"]), ["b"])
        self.assertEqual(list(report["missing"]), ["absent"])

    def test_unversioned(self):
        report = modules.check({"a": 8}, {}, {"a": {None: {"a.ko"}}})
        self.assertEqual(report["unversioned_kernel_imports"], ["a"])


class LayoutTests(unittest.TestCase):
    def test_bad_btf(self):
        with self.assertRaises(ValueError):
            layout.parse(b"not a kernel image")

    def test_field_offset(self):
        names = b"\x00task_struct\x00scx\x00"
        member = struct.pack("<III", 13, 0, 16)
        types = struct.pack("<III", 1, (4 << 24) | 1, 8) + member
        header = layout.HEADER + struct.pack("<4I", 0, len(types), len(types), len(names))
        data = layout.parse(header + types + names)
        self.assertEqual(data["task_struct"]["bits"]["scx"], (16, 0))

    def test_same_size_changed_field(self):
        a = {"task_struct": {"size": 16, "bits": {"scx": (8, 0)}}}
        b = {"task_struct": {"size": 16, "bits": {"scx": (16, 0)}}}
        self.assertIn("scx", layout.compare(a, b)["task_struct"]["fields"])

    def test_missing_type(self):
        self.assertIn("task_struct", layout.compare({}, {}))
