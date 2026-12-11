import hashlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import install_hanlin_sdk as bootstrap


class BootstrapTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.host = Path(directory.name).resolve()
        self.installed = self.host / "Vendor/HanlinSDK/Scripts/SDK"
        self.installed.mkdir(parents=True)
        self.files = {"install.py": b"installer", "native_artifacts.py": b"helper"}
        self.lock = {
            "revision": "a" * 40,
            "installerSHA256": hashlib.sha256(self.files["install.py"]).hexdigest(),
            "nativeArtifactsSHA256": hashlib.sha256(self.files["native_artifacts.py"]).hexdigest(),
        }

    def invoke(self, check):
        (self.host / "HanlinSDK.lock.json").write_text(json.dumps(self.lock))
        for name, data in self.files.items():
            (self.installed / name).write_bytes(data)

        def download(url, timeout):
            return io.BytesIO(self.files[url.rsplit("/", 1)[1]])

        script = self.host / "apps/apple/script/install_hanlin_sdk.py"
        args = [str(script)] + (["--check"] if check else ["--source-cache", str(self.host)])
        with patch.object(bootstrap, "__file__", str(script)), patch.object(bootstrap.sys, "argv", args), \
                patch.object(bootstrap, "urlopen", side_effect=download) as self.fetch, \
                patch.object(bootstrap.subprocess, "run") as self.run:
            bootstrap.main()

    def test_valid_pair_preserves_install_check_and_cloud_sync(self):
        for check in (False, True):
            with self.subTest(check=check):
                self.invoke(check)
                self.assertEqual(self.fetch.call_count, 0 if check else 2)
                install, sync = self.run.call_args_list
                self.assertEqual(Path(install.args[0][1]).name, "install.py")
                self.assertEqual(install.args[0][2:], ["--host-root", str(self.host)] +
                                 (["--check"] if check else ["--source-cache", str(self.host)]))
                self.assertEqual(Path(sync.args[0][1]), self.host / "cloud/sync-hanlin-sdk.py")
                self.assertEqual("--check" in sync.args[0], check)

    def test_changed_bytes_stop_before_installer_or_cloud_sync(self):
        for check in (False, True):
            for name, data in list(self.files.items()):
                with self.subTest(check=check, name=name), patch.dict(self.files, {name: data + b"!"}):
                    with self.assertRaisesRegex(SystemExit, name):
                        self.invoke(check)
                    self.run.assert_not_called()

    def test_missing_or_malformed_pins_stop_before_fetch_or_execution(self):
        for key in ("installerSHA256", "nativeArtifactsSHA256"):
            for value in (None, 42, "abc", "z" * 64):
                with self.subTest(key=key, value=value), patch.dict(self.lock):
                    if value is None:
                        del self.lock[key]
                    else:
                        self.lock[key] = value
                    with self.assertRaisesRegex(SystemExit, key):
                        self.invoke(False)
                    self.fetch.assert_not_called()
                    self.run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
