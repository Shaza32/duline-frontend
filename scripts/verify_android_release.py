"""Fail-closed checks for a locally built production Android App Bundle."""

import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
import zipfile


PACKAGE = "at.nestly.app"
PROJECT = "nestly-db1cf"
API_URL = "https://duline-frankfurt.onrender.com"
ANDROID = "{http://schemas.android.com/apk/res/android}"
ABIS_64 = {"arm64-v8a": 183, "x86_64": 62}


class GateError(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise GateError(reason)


def command(reason, *args):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
    require(result.returncode == 0, reason)
    return result.stdout


def configured(name, pattern):
    value = os.environ.get(name, "")
    require(re.fullmatch(pattern, value), f"Missing or malformed {name}")
    return value


def release_configuration():
    version = configured("ANDROID_RELEASE_VERSION", r"[0-9]+\.[0-9]+\.[0-9]+\+[1-9][0-9]*")
    name, code = version.split("+")
    minimum = configured("ANDROID_RELEASE_MIN_SDK", r"[1-9][0-9]*")
    target = configured("ANDROID_RELEASE_TARGET_SDK", r"[1-9][0-9]*")
    require(int(minimum) <= int(target) and int(target) >= 36, "SDK approval is inconsistent")
    require(int(code) <= 2100000000, "Version code exceeds the Play limit")
    configured("ANDROID_UPLOAD_CERT_SHA256", r"(?i)(?:[a-f0-9]{64}|(?:[a-f0-9]{2}:){31}[a-f0-9]{2})")
    app_id = configured("ANDROID_PRODUCTION_FIREBASE_APP_ID", r"1:[0-9]+:android:[a-f0-9]+")
    return name, code, minimum, target, app_id


def check_inputs():
    name, code, _, _, app_id = release_configuration()
    versions = re.findall(r"^version:\s*(\S+)[ \t]*$", Path("pubspec.yaml").read_text(encoding="utf-8"), re.M)
    require(versions == [f"{name}+{code}"], "Approved version differs from pubspec")
    for key in os.environ:
        require(not key.upper().startswith(("DULINE_", "ORG_GRADLE_PROJECT_", "FLUTTER_BUILD_")),
                "Unexpected build override environment variable")
    app = Path("android/app")
    for file in app.rglob("google-services.json"):
        relative = file.relative_to(app).as_posix()
        if relative.startswith("build/") or relative.startswith("src/debug/"):
            continue
        require(relative == "google-services.json", "Unexpected release Firebase configuration source")
    google = json.loads((app / "google-services.json").read_text(encoding="utf-8"))
    clients = [client["client_info"] for client in google["client"]
               if client["client_info"].get("android_client_info", {}).get("package_name") == PACKAGE]
    require(google["project_info"]["project_id"] == PROJECT and len(clients) == 1
            and clients[0]["mobilesdk_app_id"] == app_id, "Production Firebase input mismatch")


def verify_manifest(data, release):
    name, code, minimum, target, _ = release
    manifest = ET.fromstring(data)
    sdk = manifest.find("uses-sdk")
    app = manifest.find("application")
    require(manifest.tag == "manifest" and manifest.get("package") == PACKAGE,
            "Unexpected Android package")
    require(manifest.get(ANDROID + "versionName") == name
            and manifest.get(ANDROID + "versionCode") == code, "Bundle version mismatch")
    require(sdk is not None and sdk.get(ANDROID + "minSdkVersion") == minimum
            and sdk.get(ANDROID + "targetSdkVersion") == target, "Bundle SDK mismatch")
    require(app is not None and app.get(ANDROID + "usesCleartextTraffic") == "false"
            and app.get(ANDROID + "networkSecurityConfig") is None
            and all(app.get(ANDROID + flag, "false") == "false"
                    for flag in ("debuggable", "testOnly")), "Unsafe release manifest")


def verify_dart_image(data, firebase_app_id):
    require(all(value.encode() in data for value in (API_URL, PROJECT, firebase_app_id)),
            "Production API or Firebase identity missing from Dart AOT image")
    require(not re.search(
        rb"https?://(?:localhost|127(?:\.[0-9]{1,3}){3}|10\.0\.2\.2|0\.0\.0\.0|\[::1\])"
        rb"(?=[:/\x00]|$)|duline-e2e-[a-z0-9]+|DULINE_E2E_SYNC", data, re.I),
        "E2E marker or local API URL present in Dart AOT image")


def verify_elf(data, abi):
    require(data[:6] == b"\x7fELF\x02\x01" and len(data) >= 64, "Invalid 64-bit ELF header")
    machine, = struct.unpack_from("<H", data, 18)
    phoff, = struct.unpack_from("<Q", data, 32)
    stride, count = struct.unpack_from("<HH", data, 54)
    require(machine == ABIS_64[abi] and stride == 56 and count > 0
            and phoff >= 64 and phoff + stride * count <= len(data), "Invalid ELF program headers")
    loads = 0
    for index in range(count):
        kind, _, offset, address, _, file_size, memory_size, alignment = struct.unpack_from(
            "<IIQQQQQQ", data, phoff + index * stride)
        if kind == 1:  # PT_LOAD
            loads += 1
            require(alignment >= 16384 and alignment & (alignment - 1) == 0
                    and offset % alignment == address % alignment
                    and file_size <= memory_size and offset + file_size <= len(data),
                    "ELF load segment is incompatible with 16 KB pages")
    require(loads > 0, "ELF has no loadable segment")


def verify_native_libraries(bundle, app_id):
    dart_abis = set()
    with zipfile.ZipFile(bundle) as archive:
        for entry in archive.infolist():
            parts = entry.filename.split("/")
            if len(parts) != 4 or parts[1] != "lib" or not parts[3].endswith(".so"):
                continue
            module, _, abi, library = parts
            require(abi in {*ABIS_64, "armeabi-v7a", "x86"}, "Unexpected native ABI")
            if abi in ABIS_64:
                verify_elf(archive.read(entry), abi)
            if module == "base" and library == "libapp.so":
                dart_abis.add(abi)
                verify_dart_image(archive.read(entry), app_id)
    require(dart_abis >= {"arm64-v8a"}, "Required arm64 Dart AOT library missing")


def verify_resources(data, app_id):
    sections = re.split(r"(?m)^\s*resource 0x[0-9a-f]+ ", data.decode("utf-8"))
    for resource, value in (("project_id", PROJECT), ("google_app_id", app_id)):
        matches = [part for part in sections
                   if re.match(rf"(?:[a-zA-Z0-9_.]+:)?string/{resource}(?:\s|$)", part)]
        require(len(matches) == 1 and re.findall(r'"([^"\r\n]*)"', matches[0]) == [value],
                "Packaged Android Firebase resources mismatch")


def verify_bundle(bundle, bundletool, tools):
    release = release_configuration()
    local_scripts = Path(__file__).resolve().parent
    bt = ("java", "-jar", str(bundletool))
    suffix = ".exe" if os.name == "nt" else ""
    aapt2 = tools / f"aapt2{suffix}"
    zipalign = tools / f"zipalign{suffix}"
    bundle_flag = f"--bundle={bundle}"
    command("AAB signature validation failed", "java", str(local_scripts / "VerifyAabSignature.java"), str(bundle))
    command("bundletool validate failed", *bt, "validate", bundle_flag)
    verify_manifest(command("Could not read bundle manifest", *bt, "dump", "manifest", bundle_flag,
                            "--module=base"), release)
    config = command("Could not read bundle configuration", *bt, "dump", "config", bundle_flag)
    require(re.findall(rb"\bPAGE_ALIGNMENT_[A-Z0-9]+\b", config) == [b"PAGE_ALIGNMENT_16K"],
            "AAB does not request 16 KB ZIP alignment")
    verify_native_libraries(bundle, release[-1])

    with tempfile.TemporaryDirectory(prefix="duline-apk-verification-") as directory:
        work = Path(directory)
        keystore = work / "synthetic.p12"
        archive = work / "release.apks"
        password = "synthetic-only"
        command("Could not create synthetic APK verification key", "keytool", "-genkeypair",
                "-keystore", str(keystore), "-storetype", "PKCS12", "-alias", "verification",
                "-storepass", password, "-keypass", password, "-dname", "CN=Synthetic APK verification",
                "-keyalg", "RSA", "-keysize", "2048", "-validity", "2")
        command("bundletool split APK generation failed", *bt, "build-apks", bundle_flag,
                f"--output={archive}", f"--aapt2={aapt2}", f"--ks={keystore}",
                "--ks-key-alias=verification",
                f"--ks-pass=pass:{password}", f"--key-pass=pass:{password}")
        apk = work / "check.apk"
        base_checked = False
        with zipfile.ZipFile(archive) as apks:
            for entry in apks.infolist():
                if not entry.filename.endswith(".apk"):
                    continue
                apk.write_bytes(apks.read(entry))
                command("Generated APK ZIP alignment failed", str(zipalign),
                        "-c", "-P", "16", "-v", "4", str(apk))
                if entry.filename == "splits/base-master.apk":
                    verify_resources(command("Could not inspect APK Firebase resources",
                                             str(aapt2), "dump", "resources", str(apk)),
                                     release[-1])
                    base_checked = True
        require(base_checked, "Generated base APK missing")
    print("Release AAB signature, manifest, Firebase identity and 16 KB checks passed.")


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["preflight"]:
            check_inputs()
            print("Release configuration preflight passed.")
        elif len(sys.argv) == 5 and sys.argv[1] == "verify":
            verify_bundle(*(Path(arg).resolve() for arg in sys.argv[2:]))
        else:
            raise GateError("Invalid verifier arguments")
    except GateError as error:
        sys.exit(f"Release verification failed: {error}")
    except Exception as error:
        sys.exit(f"Release verification failed: {type(error).__name__}")
