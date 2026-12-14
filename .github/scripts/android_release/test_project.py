import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from android_release.project import REGISTRY, WORKFLOW, inspect_project


APP = "apps/team/brand_app"
GRADLE = APP + "/android/app/build.gradle.kts"
MAIN = APP + "/android/app/src/main"
MANIFEST = MAIN + "/AndroidManifest.xml"
BUILD = '''plugins {
    id("com.android.application")
}
android {
    defaultConfig {
        applicationId = "com.brand.mobile"
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}
'''
FLOW = """on:
  workflow_dispatch:
    inputs:
      app:
        type: choice
        options:
          - older
      artifact:
        type: choice
        options:
          - appbundle
          - apk
"""


class ProjectTest(unittest.TestCase):
    def setUp(self):
        workspace = TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.root = Path(workspace.name).resolve()
        self.put(REGISTRY, json.dumps({"schema_version": 1, "apps": {
            "older": {"path": "apps/older", "secret_prefix": "OLD",
                      "display_name": "Other", "application_id": "com.older.mobile"}
        }}))
        self.put(WORKFLOW, FLOW)
        self.put(APP + "/pubspec.yaml", "version: '1.2.3+71' # build\n")
        self.put(MANIFEST, '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
                 '<application android:label="Brand App" /></manifest>')
        self.put(GRADLE, BUILD)
        self.put(APP + "/android/.gitignore", "local.properties\nkey.properties\n")

    def put(self, file, content):
        path = self.root / file
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def register(self):
        for file, text in inspect_project(self.root, APP).edits.items():
            self.put(file, text)

    def test_plans_only_needed_edits_and_is_repeatable(self):
        plan = inspect_project(self.root, APP + "/")
        self.assertFalse(plan.registered)
        self.assertEqual((plan.name, plan.key, plan.prefix, plan.package, plan.version, plan.number),
                         ("Brand App", "brand_app", "BRAND_APP", "com.brand.mobile", "1.2.3", 71))
        self.assertEqual((self.root / GRADLE).read_text(), BUILD)
        self.assertEqual((self.root / WORKFLOW).read_text(), FLOW)
        self.assertFalse((self.root / APP / ".gitignore").exists())
        self.assertEqual(plan.edits[APP + "/.gitignore"], "/artifacts/\n")
        self.assertEqual(plan.edits[APP + "/android/.gitignore"],
                         "local.properties\nkey.properties\n**/*.jks\n**/*.keystore\n")
        self.assertEqual(plan.edits[WORKFLOW], FLOW.replace("- older\n", "- older\n          - brand_app\n"))
        self.assertIn('rootProject.file("key.properties")', plan.edits[GRADLE])
        self.assertIn('storeFile = file(properties.getProperty("storeFile"))', plan.edits[GRADLE])
        self.assertIn('signingConfig = releaseSigning', plan.edits[GRADLE])
        self.assertIn('id("com.android.application")', plan.edits[GRADLE])
        self.register()
        registered = inspect_project(self.root, "brand_app")
        self.assertTrue(registered.registered)
        self.assertEqual(registered.path, APP)
        self.assertFalse(registered.edits)
        self.assertEqual(registered, inspect_project(self.root, APP))

    def test_resolves_default_string_resource_and_optional_prefix(self):
        self.put(MANIFEST, (self.root / MANIFEST).read_text().replace("Brand App", "@string/title"))
        self.put(MAIN + "/res/values/strings.xml", '<resources><string name="title">品牌</string></resources>')
        plan = inspect_project(self.root, APP, prefix="BRAND")
        self.assertEqual((plan.name, plan.prefix), ("品牌", "BRAND"))

    def test_refuses_custom_signing_flavors_and_placeholder_packages(self):
        for old, replacement in [('getByName("debug")', 'getByName("oldKey")'),
                                 ("buildTypes {", "productFlavors {"),
                                 ("com.brand", "com.example"),
                                 ("flutter.versionCode", "1")]:
            with self.subTest(replacement), self.assertRaises(ValueError):
                self.put(GRADLE, BUILD.replace(old, replacement))
                inspect_project(self.root, APP)

    def test_rejects_duplicate_and_changed_identity(self):
        for args in (dict(name="other"), dict(prefix="OLD"), dict(prefix="bad-value"), dict(name="../bad")):
            with self.subTest(args), self.assertRaises(ValueError):
                inspect_project(self.root, APP, **args)
        self.put(GRADLE, BUILD.replace("com.brand", "com.older"))
        with self.assertRaisesRegex(ValueError, "冲突"):
            inspect_project(self.root, APP)
        self.put(GRADLE, BUILD)
        self.register()
        with self.assertRaisesRegex(ValueError, "前缀"):
            inspect_project(self.root, APP, prefix="NEW")
        self.put(GRADLE, BUILD.replace("com.brand", "com.elsewhere"))
        with self.assertRaisesRegex(ValueError, "包名"):
            inspect_project(self.root, APP)

    def test_rejects_links_and_unsafe_paths(self):
        for selector in ("/tmp/app", "apps/foo/../../bad", "apps/./x", "../bad"):
            with self.subTest(selector), self.assertRaises(ValueError):
                inspect_project(self.root, selector)
        (self.root / "apps/linked").symlink_to(self.root / APP, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "符号链接"):
            inspect_project(self.root, "linked")
        (self.root / APP / ".gitignore").symlink_to(self.root / WORKFLOW)
        with self.assertRaisesRegex(ValueError, "符号链接"):
            inspect_project(self.root, APP)

    def test_rejects_ambiguous_workflow_and_invalid_version(self):
        self.put(WORKFLOW, FLOW.replace("      app:", "      something_else:"))
        with self.assertRaisesRegex(ValueError, "工作流"):
            inspect_project(self.root, APP)
        self.put(WORKFLOW, FLOW)
        for value in ("1.0.0", "1.0.0+0", "1.0.0+2100000001", "1.0.0+1\nversion: 2.0.0+2"):
            self.put(APP + "/pubspec.yaml", "version: " + value)
            with self.subTest(value), self.assertRaisesRegex(ValueError, "版本"):
                inspect_project(self.root, APP)
