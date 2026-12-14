"""Offline discovery and onboarding tests using the same release template as the CLI."""
from pathlib import Path
import plistlib
import shutil
import tempfile
import unittest

from ios_release.project import discover, scaffold, METADATA, WORKFLOWS, TEMPLATE


ROOT = Path(__file__).resolve().parents[3]


class ProjectTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.app = self.root / "apps/new_app/client"
        self.template = self.root / WORKFLOWS / TEMPLATE
        self.template.parent.mkdir(parents=True)
        shutil.copyfile(ROOT / WORKFLOWS / TEMPLATE, self.template)
        self.write("pubspec.yaml", "version: '2.4.8+18' # production\n")
        self.write("pubspec.lock", "packages:\n  file_picker: {}\n")
        self.write("ios/Podfile", "platform :ios, '15.0'\n")
        self.write("ios/Podfile.lock", "PODS: []\n")
        self.write("ios/Runner.xcworkspace/contents.xcworkspacedata",
                   '<Workspace><FileRef location="group:Runner.xcodeproj"/></Workspace>')
        self.scheme = "ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme"
        self.write(self.scheme, '<Scheme><BuildActionEntry buildForArchiving="YES">'
                   '<BuildableReference BlueprintIdentifier="A" BlueprintName="Runner"/>'
                   '</BuildActionEntry><ArchiveAction buildConfiguration="Release"/></Scheme>')
        self.settings = {"CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)", "CFBundleDisplayName": "New App",
                         "CFBundleShortVersionString": "$(FLUTTER_BUILD_NAME)",
                         "CFBundleVersion": "$(FLUTTER_BUILD_NUMBER)"}
        self.write("ios/Runner/Info.plist", plistlib.dumps(self.settings).decode())
        self.objects = {
            "P": {"targets": ["A"]},
            "A": {"isa": "PBXNativeTarget", "productType": "com.apple.product-type.application",
                  "name": "Runner", "buildConfigurationList": "L"},
            "L": {"buildConfigurations": ["D", "R"]},
            "D": {"name": "Debug", "buildSettings": {"PRODUCT_BUNDLE_IDENTIFIER": "org.fake.debug"}},
            "R": {"name": "Release", "buildSettings": {"PRODUCT_BUNDLE_IDENTIFIER": "org.fake.client"}},
        }
        self.save_project()

    def write(self, name, data):
        dest = self.app / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(data, encoding="utf-8")

    def save_project(self):
        doc = {"rootObject": "P", "objects": self.objects}
        self.write("ios/Runner.xcodeproj/project.pbxproj", plistlib.dumps(doc).decode())

    def test_inspect_only_then_generate_and_rediscover(self):
        project = discover(self.root, "new_app")
        self.assertEqual(project, discover(self.root, "apps/new_app/client/"))
        self.assertEqual((project.bundle, project.scheme, project.version), ("org.fake.client", "Runner", "2.4.8+18"))
        self.assertEqual(project.environment, "new-app-production")
        self.assertIn("90683", " ".join(project.warnings))
        self.assertFalse(project.workflow.exists())
        self.assertFalse((self.app / METADATA).exists())
        self.assertCountEqual(scaffold(self.root, project), [project.workflow, self.app / METADATA])
        self.assertEqual((self.app / METADATA).read_text(), "{}\n")
        text = project.workflow.read_text()
        self.assertIn('--app-name "New App"', text)
        self.assertIn("--app-key new-app", text)
        self.assertIn('--project-directory apps/new_app/client', text)
        self.assertIn('default: "2.4.8"', text)
        self.assertNotRegex(text.lower(), "langpack|trafx")
        self.assertEqual(discover(self.root, "new_app"), project)
        self.assertEqual(scaffold(self.root, project), [])

    def test_no_app_name_injection_or_metadata_overwrite(self):
        self.settings["CFBundleDisplayName"] = 'Name" $(exit) ${{ always() }}'
        self.write("ios/Runner/Info.plist", plistlib.dumps(self.settings).decode())
        self.write("ios/Podfile", "Pod::PICKER_MEDIA = false\n")
        self.write(METADATA, "custom: original")
        project = discover(self.root, "new_app")
        self.assertFalse(project.warnings)
        self.assertEqual(scaffold(self.root, project), [project.workflow])
        self.assertNotIn("$(exit)", project.workflow.read_text())
        self.assertEqual((self.app / METADATA).read_text(), "custom: original")

    def test_reject_unsafe_paths_and_ambiguous_children(self):
        for selector in ("..", "apps/new_app/../new_app", "apps/a;echo", "/apps/other", "apps/a b"):
            with self.subTest(selector=selector), self.assertRaises(RuntimeError):
                discover(self.root, selector)
        (self.root / "apps/second").symlink_to(self.app)
        with self.assertRaises(RuntimeError):
            discover(self.root, "second")
        (self.app / "app-store").symlink_to(self.root)
        with self.assertRaises(RuntimeError):
            discover(self.root, "new_app")
        self.write("../other/pubspec.yaml", "version: 1.0.0+1")
        self.write("../other/ios/Podfile", "")
        with self.assertRaisesRegex(RuntimeError, "唯一"):
            discover(self.root, "new_app")

    def test_reject_unmapped_extension_and_wrong_scheme(self):
        self.objects["P"]["targets"].append("B")
        self.objects["B"] = dict(self.objects["A"], name="Widget", productType="com.apple.product-type.app-extension")
        self.save_project()
        with self.assertRaisesRegex(RuntimeError, "Widget"):
            discover(self.root, "new_app")
        self.write(self.scheme, (self.app / self.scheme).read_text().replace("Release", "Profile"))
        with self.assertRaisesRegex(RuntimeError, "scheme"):
            discover(self.root, "new_app")

    def test_refuse_stale_plan_and_unsafe_workflows(self):
        project = discover(self.root, "new_app")
        self.write("pubspec.yaml", "version: 2.0.0+2")
        with self.assertRaises(RuntimeError):
            scaffold(self.root, project)
        scaffold(self.root, discover(self.root, "new_app"))
        original = project.workflow.read_text()
        for key, unsafe in (('submit_to_review: "false"', 'submit_to_review: "true"'),
                            ('--auto-create-store-version false', '--auto-create-store-version true'),
                            ('build_number: ${{ inputs.build_number }}', 'build_number: "123"'),
                            ('environment: new-app-production', 'environment: langpack-production')):
            project.workflow.write_text(original.replace(key, unsafe))
            with self.subTest(key=key), self.assertRaises(RuntimeError):
                discover(self.root, "new_app")
        project.workflow.write_text(original)
        (project.workflow.parent / "duplicate.yml").write_text(original)
        with self.assertRaisesRegex(RuntimeError, "多个"):
            discover(self.root, "new_app")

    def test_repository_nonstandard_workflows(self):
        photo = discover(ROOT, "photo")
        self.assertEqual(photo.workflow.name, "photo-ios-ci.yml")
        self.assertEqual(photo.inputs, {"submit": "false", "auto_create_store_version": "false",
                                        "update_asc_text_metadata": "false", "replace_asc_media": "false",
                                        "release_notes_json": "{}"})
        self.assertEqual(discover(ROOT, "donesome").environment, "hearthio-production")
        self.assertEqual(discover(ROOT, "tripcost").targets, 2)
        self.assertEqual(discover(ROOT, "langpack").inputs, {})
