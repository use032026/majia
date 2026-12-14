"""Tests only use disposable, synthetic credentials outside the repository."""

import base64
import hashlib
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from android_release.signing import create_signing, load_signing, signing_dir


class SigningTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.directory = self.base / "A Sample"

    def test_name(self):
        with patch.object(Path, "home", return_value=self.base):
            self.assertEqual(signing_dir("A Sample"), self.base / "Documents/AppSigning/A Sample")
            for name in ("", ".", "../outside", "/etc", "a\\b", "x\n", " leading", "a:b"):
                with self.assertRaises(ValueError):
                    signing_dir(name)

    def test_does_not_generate_over_partial_keys(self):
        self.assertIsNone(load_signing(self.directory))
        self.assertFalse(self.directory.exists())
        self.directory.mkdir()
        self.assertIsNone(load_signing(self.directory))
        old = self.directory / "upload-keystore.jks"
        old.write_bytes(b"previously-created")
        with self.assertRaises(ValueError):
            load_signing(self.directory)
        with self.assertRaises(ValueError):
            create_signing(self.directory, "A Sample")
        self.assertEqual(old.read_bytes(), b"previously-created")

    def test_rejects_unsafe_directories(self):
        self.directory.mkdir()
        (self.base / "link").symlink_to(self.directory)
        (self.base / "repo/.git").mkdir(parents=True)
        self.directory.chmod(0o777)
        for path in (self.base / "link/key", self.base / "repo/key", self.directory):
            with self.assertRaises(ValueError):
                load_signing(path)
            with self.assertRaises(ValueError):
                create_signing(path, "A Sample")
        self.assertFalse(any(self.directory.iterdir()))

    def test_rejects_linked_or_insecure_files(self):
        self.directory.mkdir()
        target = self.base / "file"
        target.write_text("synthetic")
        target.chmod(0o600)
        path = self.directory / "key.properties"
        path.symlink_to(target)
        with self.assertRaisesRegex(ValueError, "链接"):
            load_signing(self.directory)
        path.unlink()
        os.link(target, path)
        with self.assertRaisesRegex(ValueError, "链接"):
            load_signing(self.directory)
        path.unlink()
        path.write_text("synthetic")
        path.chmod(0o644)
        with self.assertRaisesRegex(ValueError, "600"):
            load_signing(self.directory)

    def test_does_not_read_other_app_store(self):
        self.directory.mkdir()
        props = self.directory / "key.properties"
        props.write_text("storeFile=../another-app.jks\nkeyAlias=upload\n"
                         "storePassword=test123\nkeyPassword=test123\n")
        props.chmod(0o600)
        with self.assertRaisesRegex(ValueError, "同目录"):
            load_signing(self.directory)

    def test_generation_fails_without_output_or_secret_leaks(self):
        with patch("android_release.signing.jdk_tool", return_value="keytool"), \
                patch("subprocess.run", return_value=subprocess.CompletedProcess(
                    [], 1, b"synthetic secret", b"synthetic secret")):
            with self.assertRaises(ValueError) as failure:
                create_signing(self.directory, "A Sample")
            self.assertNotIn("synthetic", str(failure.exception))
            self.assertFalse(any(self.directory.iterdir()))

    def test_real_jks_round_trip(self):
        with patch("subprocess.run", wraps=subprocess.run) as run:
            key = create_signing(self.directory, "测试 App, Demo+1")
        self.assertEqual(set(p.name for p in self.directory.iterdir()),
                         {"upload-keystore.jks", "key.properties"})
        self.assertEqual(self.directory.stat().st_mode & 0o777, 0o700)
        for path in self.directory.iterdir():
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        self.assertTrue(key.store.read_bytes().startswith(bytes.fromhex("feedfeed")))
        self.assertTrue(key.store_password != key.key_password)
        for password in (key.store_password, key.key_password):
            self.assertFalse(password in repr(key) or password in repr(run.call_args_list))
        self.assertEqual(key.fingerprint, hashlib.sha256(key.certificate).hexdigest().upper())
        expected = {
            "DEMO_ANDROID_KEYSTORE_BASE64": base64.b64encode(key.store.read_bytes()),
            "DEMO_ANDROID_KEYSTORE_PASSWORD": key.store_password.encode(),
            "DEMO_ANDROID_KEY_PASSWORD": key.key_password.encode(),
            "DEMO_ANDROID_KEY_ALIAS": b"upload",
        }
        self.assertTrue(expected == key.secrets("DEMO"))
        with self.assertRaises(ValueError):
            create_signing(self.directory, "A Sample")
        self.assertEqual(load_signing(self.directory).fingerprint, key.fingerprint)
        props = self.directory / "key.properties"
        props.write_text(props.read_text().replace(key.key_password, "wrong-password"))
        with self.assertRaisesRegex(ValueError, "certreq"):
            load_signing(self.directory)
