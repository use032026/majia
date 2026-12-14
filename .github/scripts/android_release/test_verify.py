import base64
import hashlib
import json
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from android_release import verify


XML = """<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="com.demo.app" android:versionName="1.0.0" android:versionCode="1">
    <application android:label="Demo" />
</manifest>"""
PARAMS = dict(package="com.demo.app", version="1.0.0", number=1, certificate=b"test")
PEM = "-----BEGIN CERTIFICATE-----\ndGVzdA==\n-----END CERTIFICATE-----\n"


def digest(data):
    return base64.b64encode(hashlib.sha256(data).digest())


class VerifyTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / "test.aab"
        self.files = {
            "base/manifest/AndroidManifest.xml": b"manifest",
            "BundleConfig.pb": b"config",
            "base/dex/classes.dex": b"classes",
            "base/lib/arm64-v8a/libapp.so": b"app",
            "base/lib/arm64-v8a/libflutter.so": b"flutter",
        }
        mf = b"Manifest-Version: 1.0\r\n\r\n"
        for name, data in self.files.items():
            # Include a wrapped filename as emitted by Signflinger.
            key = name.encode().replace(b"AndroidManifest", b"Android\r\n Manifest")
            mf += b"Name: " + key + b"\r\nSHA-256-Digest: " + digest(data) + b"\r\n\r\n"
        self.files["META-INF/UPLOAD.RSA"] = b"fixture"
        self.files["META-INF/UPLOAD.SF"] = b"SHA-256-Digest-Manifest: " + digest(mf) + b"\r\n"
        self.files["META-INF/MANIFEST.MF"] = mf

    def write(self, changes=None):
        with zipfile.ZipFile(self.path, "w") as z:
            for name, data in {**self.files, **(changes or {})}.items():
                if data is not None:
                    z.writestr(name, data)

    @patch.object(verify, "_bundletool", return_value=["bundletool"])
    @patch.object(verify, "jdk_tool", side_effect=lambda name: name)
    def test_verification_and_signflinger_warning(self, _jdk, _bt):
        self.write()
        warning = "jar verified.\nWarning: \n- Manifest is missing when reading via JarInputStream\n- Entry foo"
        with patch.object(verify, "_run", side_effect=[PEM, "", warning, "", XML]) as run:
            summary = verify.verify_aab(self.path, **PARAMS)
        self.assertEqual(summary["verified_payloads"], 5)
        self.assertEqual(summary["abis"], ["arm64-v8a"])
        self.assertIn("JarInputStream", summary["warnings"][0])
        self.assertIn("-strict", run.call_args_list[2].args[0])
        self.assertIn("validate", run.call_args_list[3].args[0])
        self.assertEqual(json.loads(json.dumps(summary))["version_code"], 1)

    @patch.object(verify, "jdk_tool", return_value="keytool")
    def test_certificate_must_match_exactly_once(self, _tool):
        for pem in ("", PEM + PEM, PEM.replace("dGVzdA==", "ZmFrZQ==")):
            with self.subTest(pem=pem), patch.object(verify, "_run", return_value=pem):
                with self.assertRaisesRegex(ValueError, "签名证书"):
                    verify._signature(self.path, PARAMS["certificate"])

    def test_reject_unsigned_modified_or_ambiguous_archive(self):
        for changes in ({"base/root/extra": b"unsigned"}, {"BundleConfig.pb": b"other"},
                        {"META-INF/UPLOAD.RSA": None}, {"META-INF/SECOND.EC": b"extra"},
                        {"META-INF/UPLOAD.SF": b"other"}, {"base/lib/arm64-v8a/libflutter.so": None}):
            with self.subTest(changes=changes), patch.object(verify, "_signature") as signer:
                self.write(changes)
                with self.assertRaises(ValueError):
                    verify.verify_aab(self.path, **PARAMS)
                signer.assert_not_called()

    def test_reject_wrong_package_version_and_debug_or_test_build(self):
        for old, new in (("com.demo.app", "com.other.app"), ("1.0.0", "1.0.1"),
                         ('versionCode="1"', 'versionCode="2"'),
                         ("<application", '<application android:debuggable="true"'),
                         ("<application", '<application android:testOnly="true"')):
            with self.subTest(new=new), self.assertRaises(ValueError):
                verify._identity(XML.replace(old, new), "com.demo.app", "1.0.0", 1)

    def test_missing_tool_fails_before_any_build(self):
        with patch.dict("os.environ", {"BUNDLETOOL_JAR": str(self.path)}):
            with self.assertRaisesRegex(ValueError, "BUNDLETOOL_JAR"):
                verify._bundletool()
