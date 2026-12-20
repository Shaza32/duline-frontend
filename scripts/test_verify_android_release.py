"""Synthetic release verifier tests. Never reads the production keystore."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import sys
import struct
import subprocess
import tempfile
import unittest
import zipfile

from verify_android_release import GateError, verify_dart_image, verify_elf, verify_manifest, verify_resources


SCRIPT = Path(__file__).with_name("VerifyAabSignature.java").resolve()
APP_ID = "1:123456:android:abc123"
APPROVAL = ("1.1.0", "19", "24", "36", APP_ID)
MANIFEST = b"""<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="at.nestly.app" android:versionName="1.1.0" android:versionCode="19">
    <uses-sdk android:minSdkVersion="24" android:targetSdkVersion="36"/>
    <application android:usesCleartextTraffic="false"/>
</manifest>"""
AOT = b"https://duline-frankfurt.onrender.com\x00nestly-db1cf\x00" + APP_ID.encode()


class SignatureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.work = Path(temp.name)
        cls.keystore = cls.work / "synthetic.p12"
        for alias in ("approved", "other"):
            cls.tool("keytool", "-genkeypair", "-keystore", str(cls.keystore), "-storetype", "PKCS12",
                     "-alias", alias, "-dname", f"CN={alias} synthetic", "-keyalg", "RSA",
                     "-validity", "2", "-storepass", "synthetic-only")
        cert = cls.tool("keytool", "-exportcert", "-keystore", str(cls.keystore),
                        "-alias", "approved", "-storepass", "synthetic-only")
        cls.fingerprint = hashlib.sha256(cert).hexdigest()
        cls.unsigned = cls.work / "unsigned.aab"
        with zipfile.ZipFile(cls.unsigned, "w") as archive:
            archive.writestr("base/manifest/AndroidManifest.xml", MANIFEST)
            archive.writestr("base/assets/test.txt", "synthetic content")
        for alias in ("approved", "other"):
            cls.tool("jarsigner", "-keystore", str(cls.keystore), "-storepass", "synthetic-only",
                     "-signedjar", str(cls.work / f"{alias}.aab"), str(cls.unsigned), alias)

    @staticmethod
    def tool(*args):
        return subprocess.run(args, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout

    def verify(self, name, fingerprint=None, use_approved=True):
        env = os.environ.copy()
        env.pop("ANDROID_UPLOAD_CERT_SHA256", None)
        if use_approved or fingerprint is not None:
            env["ANDROID_UPLOAD_CERT_SHA256"] = self.fingerprint if fingerprint is None else fingerprint
        return subprocess.run(["java", str(SCRIPT), str(self.work / name)], env=env,
                              capture_output=True, check=False)

    def test_signed_archive_and_play_fingerprint_notation(self):
        for fingerprint in (self.fingerprint, ":".join(
                self.fingerprint[index:index + 2].upper() for index in range(0, 64, 2))):
            result = self.verify("approved.aab", fingerprint)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_unsigned_archive(self):
        self.assertNotEqual(self.verify("unsigned.aab").returncode, 0)

    def test_wrong_signer(self):
        self.assertNotEqual(self.verify("other.aab").returncode, 0)

    def test_missing_and_malformed_fingerprint(self):
        self.assertNotEqual(self.verify("approved.aab", use_approved=False).returncode, 0)
        self.assertNotEqual(self.verify("approved.aab", "broken").returncode, 0)

    def test_unsigned_payload_including_meta_inf(self):
        for index, name in enumerate(("base/assets/extra.txt", "META-INF/unsigned-data", "META-INF/EXTRA.SF")):
            filename = f"added-{index}.aab"
            path = self.work / filename
            path.write_bytes((self.work / "approved.aab").read_bytes())
            with zipfile.ZipFile(path, "a") as archive:
                archive.writestr(name, "unsigned content")
            self.assertNotEqual(self.verify(filename).returncode, 0)

    def test_tampered_payload(self):
        with zipfile.ZipFile(self.work / "approved.aab") as signed:
            with zipfile.ZipFile(self.work / "tampered.aab", "w") as modified:
                for name in signed.namelist():
                    modified.writestr(name, b"tampered" if name.endswith("/test.txt") else signed.read(name))
        self.assertNotEqual(self.verify("tampered.aab").returncode, 0)


class ArtifactPolicyTests(unittest.TestCase):
    def test_production_manifest(self):
        verify_manifest(MANIFEST, APPROVAL)

    def test_rejects_wrong_identity_version_sdk_and_debug_configuration(self):
        for original, replacement in (
            (b'at.nestly.app"', b'at.nestly.app.e2e"'),
            (b'1.1.0"', b'1.0.2"'),
            (b'19"', b'18"'),
            (b'36"', b'35"'),
            (b'24"', b'23"'),
            (b'usesCleartextTraffic="false"', b'usesCleartextTraffic="true"'),
            (b'<application ', b'<application android:debuggable="true" '),
            (b'<application ', b'<application android:testOnly="true" '),
            (b'<application ', b'<application android:networkSecurityConfig="@xml/debug_network_security" '),
        ):
            with self.subTest(field=original, replacement=replacement):
                with self.assertRaises(GateError):
                    verify_manifest(MANIFEST.replace(original, replacement), APPROVAL)

    def test_dart_image_production_and_e2e_markers(self):
        verify_dart_image(AOT, APP_ID)
        for marker in (b"http://127.0.0.1:18080", b"http://10.0.2.2:18080",
                       b"duline-e2e-5fdcb", b"DULINE_E2E_SYNC utc="):
            with self.subTest(marker=marker), self.assertRaises(GateError):
                verify_dart_image(AOT + b"\x00" + marker, APP_ID)
        with self.assertRaises(GateError):
            verify_dart_image(AOT.replace(b"https://", b"http://"), APP_ID)

    def test_android_firebase_resources(self):
        data = (f'Package name=at.nestly.app id=7f\n'
                f'  resource 0x7f010001 string/google_app_id\n    () "{APP_ID}"\n'
                '  resource 0x7f010002 string/project_id\n    () "nestly-db1cf"\n'
                '  resource 0x7f010003 string/unrelated\n    () "value"\n').encode()
        verify_resources(data, APP_ID)
        for old, new in ((b"nestly-db1cf", b"duline-e2e-test"), (APP_ID.encode(), b"other")):
            with self.subTest(field=old), self.assertRaises(GateError):
                verify_resources(data.replace(old, new), APP_ID)

    def test_elf_load_alignment(self):
        elf = bytearray(120)
        elf[:6] = b"\x7fELF\x02\x01"
        struct.pack_into("<H", elf, 18, 183)
        struct.pack_into("<Q", elf, 32, 64)
        struct.pack_into("<HH", elf, 54, 56, 1)
        struct.pack_into("<IIQQQQQQ", elf, 64, 1, 5, 0, 0, 0, len(elf), len(elf), 16384)
        verify_elf(elf, "arm64-v8a")
        for alignment in (4096, 24576):
            struct.pack_into("<Q", elf, 112, alignment)
            with self.subTest(alignment=alignment), self.assertRaises(GateError):
                verify_elf(elf, "arm64-v8a")


def test_bundletool_fixture(bundletool, tools):
    """Build and verify a tiny synthetic bundle using the real Android tools."""
    suffix = ".exe" if os.name == "nt" else ""
    aapt2 = tools / f"aapt2{suffix}"
    run = SignatureTests.tool
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        manifest = work / "AndroidManifest.xml"
        manifest.write_bytes(MANIFEST.replace(b"<application ", b'<application android:hasCode="false" '))
        strings = work / "res" / "values" / "strings.xml"
        strings.parent.mkdir(parents=True)
        strings.write_text(
            f'<resources><string name="project_id">nestly-db1cf</string>'
            f'<string name="google_app_id">{APP_ID}</string></resources>', encoding="utf-8")
        compiled = work / "compiled.zip"
        linked = work / "linked.apk"
        android_jar = tools.parent.parent / "platforms" / "android-36" / "android.jar"
        run(str(aapt2), "compile", "--dir", str(work / "res"), "-o", str(compiled))
        run(str(aapt2), "link", "--proto-format", "-o", str(linked), "--manifest", str(manifest),
            "-I", str(android_jar), str(compiled))
        native = bytearray(120)
        native[:6] = b"\x7fELF\x02\x01"
        struct.pack_into("<H", native, 18, 183)
        struct.pack_into("<Q", native, 32, 64)
        struct.pack_into("<HH", native, 54, 56, 1)
        struct.pack_into("<IIQQQQQQ", native, 64, 1, 5, 0, 0, 0, 120, 120, 16384)
        base = work / "base.zip"
        with zipfile.ZipFile(base, "w") as archive, zipfile.ZipFile(linked) as proto:
            for name in proto.namelist():
                archive.writestr("manifest/" + name if name == "AndroidManifest.xml" else name,
                                 proto.read(name))
            archive.writestr("lib/arm64-v8a/libapp.so", native + AOT)
        config = work / "config.json"
        config.write_text(json.dumps({"optimizations": {"uncompressNativeLibraries":
                          {"enabled": True, "alignment": "PAGE_ALIGNMENT_16K"}}}), encoding="utf-8")
        bundle = work / "fixture.aab"
        run("java", "-jar", str(bundletool), "build-bundle", f"--modules={base}",
            f"--output={bundle}", f"--config={config}")
        key = work / "synthetic.p12"
        run("keytool", "-genkeypair", "-keystore", str(key), "-storepass", "synthetic-only",
            "-alias", "fixture", "-dname", "CN=Synthetic fixture", "-keyalg", "RSA", "-validity", "2")
        cert = run("keytool", "-exportcert", "-keystore", str(key), "-storepass", "synthetic-only",
                   "-alias", "fixture")
        run("jarsigner", "-keystore", str(key), "-storepass", "synthetic-only", str(bundle), "fixture")
        env = dict(os.environ, ANDROID_RELEASE_VERSION="1.1.0+19", ANDROID_RELEASE_MIN_SDK="24",
                   ANDROID_RELEASE_TARGET_SDK="36", ANDROID_PRODUCTION_FIREBASE_APP_ID=APP_ID,
                   ANDROID_UPLOAD_CERT_SHA256=hashlib.sha256(cert).hexdigest())
        subprocess.run([sys.executable, "-B", str(SCRIPT.with_name("verify_android_release.py")),
                        "verify", str(bundle), str(bundletool), str(tools)], env=env, check=True)


if __name__ == "__main__":
    if len(sys.argv) > 1:
        parser = argparse.ArgumentParser()
        parser.add_argument("--bundle-fixture", nargs=2, type=Path, required=True,
                            metavar=("BUNDLETOOL", "BUILD_TOOLS"))
        args = parser.parse_args()
        test_bundletool_fixture(*args.bundle_fixture)
    else:
        unittest.main()
