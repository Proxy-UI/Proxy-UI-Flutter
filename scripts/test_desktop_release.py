import io
import json
from pathlib import Path
import tarfile
import tempfile
import unittest
import zipfile

from collect_desktop_release import collect, digest
from package_windows_portable import package
from release_artifact_name import artifact_name
from stage_windows_installer import stage
from stage_native_release import archive_name, stage as stage_native


class DesktopReleaseTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.artifacts = self.root / 'artifacts'
        self.artifacts.mkdir()
        bundle = self.root / 'bundle'
        (bundle / 'data').mkdir(parents=True)
        for name in ('CipherRelay.exe', 'http_proxy.dll', 'cipherrelay-updater.exe', 'cipherrelay-app-launcher.exe', 'wintun.dll', 'flutter_windows.dll', 'data/icudtl.dat'):
            (bundle / name).write_bytes(b'fixture')
        self.zip = package(bundle, self.artifacts / 'windows-packages')
        self.exe = self.artifacts / artifact_name('windows', 'x64-setup', 'exe')
        self.exe.write_bytes(b'MZfixture')
        linux = self.artifacts / artifact_name('linux', 'x64', 'tar.gz')
        with tarfile.open(linux, 'w:gz') as archive:
            for name in ('CipherRelay/CipherRelay', 'CipherRelay/lib/libhttp_proxy.so', 'CipherRelay/data/icudtl.dat'):
                info = tarfile.TarInfo(name)
                info.size = 7
                archive.addfile(info, io.BytesIO(b'fixture'))
        self.dmg = self.artifacts / artifact_name('macos', 'universal', 'dmg')
        self.dmg.write_bytes(b'fixture')
        # Derive the fixture's version from the same public filename contract.
        version, build = self.dmg.name.removeprefix('cipherrelay-v').split('-')[:2]
        self.tag = 'v' + version
        (self.artifacts / 'macos-verification').mkdir()
        (self.artifacts / 'macos-verification/release.json').write_text(json.dumps({
            'version': version, 'build': build, 'architectures': ['arm64', 'x86_64'],
            'team_id': '5T7QB722FM', 'mounted_app_verified': True,
            'sha256': digest(self.dmg), 'size': self.dmg.stat().st_size,
        }))
        (self.artifacts / 'native-libs').mkdir()
        (self.artifacts / 'native-libs/native-release-manifest.json').write_text(json.dumps({
            'version': '0.4.37', 'source_commit': 'a' * 40,
        }))

    def run_collect(self):
        return collect(self.artifacts, self.root / 'release', self.tag, '0.4.37', 'b' * 40)

    def test_complete_desktop_matrix_has_hashes_and_provenance(self):
        manifest = self.run_collect()
        self.assertEqual(len(manifest['assets']), 4)
        self.assertEqual(manifest['native_source_commit'], 'a' * 40)
        self.assertEqual(len((self.root / 'release/SHA256SUMS').read_text().splitlines()), 4)

    def test_modified_dmg_cannot_reuse_verification_report(self):
        self.dmg.write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'macOS report'):
            self.run_collect()

    def test_native_helpers_are_inputs_not_extra_release_installers(self):
        for arch in ('x64', 'arm64'):
            helper = self.artifacts / f'native-libs/windows/{arch}/cipherrelay-updater.exe'
            helper.parent.mkdir(parents=True)
            helper.write_bytes(b'MZhelper')
        manifest = self.run_collect()
        self.assertEqual(len(manifest['assets']), 4)
        self.assertFalse((self.root / 'release/cipherrelay-updater.exe').exists())

    def test_extra_executable_outside_native_inputs_prevents_publication(self):
        (self.artifacts / 'cipherrelay-updater.exe').write_bytes(b'MZunexpected')
        with self.assertRaisesRegex(ValueError, 'matrix mismatch'):
            self.run_collect()

    def test_missing_installer_prevents_publication(self):
        self.exe.unlink()
        with self.assertRaisesRegex(ValueError, 'matrix mismatch'):
            self.run_collect()

    def test_mobile_or_old_package_cannot_join_release(self):
        (self.artifacts / 'old.apk').write_bytes(b'old')
        with self.assertRaisesRegex(ValueError, 'matrix mismatch'):
            self.run_collect()

    def test_wrong_tag_cannot_label_old_version(self):
        with self.assertRaisesRegex(ValueError, 'tag must match'):
            collect(self.artifacts, self.root / 'release', 'v0.0.0', '0.4.37', 'b' * 40)

    def test_fastforge_installer_is_staged_without_changing_bytes(self):
        version, build = self.exe.name.removeprefix('cipherrelay-v').split('-')[:2]
        original = self.root / f'proxy_ui-{version}+{build}-windows-setup.exe'
        original.write_bytes(b'MZinstaller')
        delivered = stage(self.root, self.root / 'staged')
        self.assertEqual(delivered.name, self.exe.name)
        self.assertEqual(delivered.read_bytes(), original.read_bytes())

    def test_old_fastforge_installer_cannot_be_relabelled_as_new_version(self):
        (self.root / 'proxy_ui-0.0.0+1-windows-setup.exe').write_bytes(b'MZold')
        with self.assertRaisesRegex(ValueError, 'exactly one'):
            stage(self.root, self.root / 'staged')


class NativeReleaseTest(unittest.TestCase):
    def test_each_input_needs_its_own_checksum_and_build_commit(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            version, target = '0.7.0', 'x86_64-pc-windows-msvc'
            name = archive_name(version, target)
            path = work / name
            targets = {target: {'http_proxy.dll': 'windows/x64/http_proxy.dll'}}
            source = 'a' * 40
            with zipfile.ZipFile(path, 'w') as bundle:
                bundle.writestr(f'{path.stem}/http_proxy.dll', b'fixture')
                bundle.writestr(f'{path.stem}/build-info.json', json.dumps({
                    'version': version, 'target': target,
                    'component': 'libhttp_proxy', 'source_commit': source,
                }))
            meta = {'version': version, 'source_commit': source, 'assets': [{
                'name': name, 'target': target, 'component': 'libhttp_proxy',
                'size': path.stat().st_size, 'sha256': digest(path),
            }]}
            manifest = work / 'release-manifest.json'
            manifest.write_text(json.dumps(meta))
            checksums = work / 'SHA256SUMS'
            checksums.write_text(f'{digest(path)}  other.zip\n')
            with self.assertRaisesRegex(ValueError, 'checksum'):
                stage_native(work, work / 'native', version, targets)
            checksums.write_text(f'{digest(path)}  {name}\n')
            stage_native(work, work / 'native', version, targets)
            self.assertEqual((work / 'native/windows/x64/http_proxy.dll').read_bytes(), b'fixture')
            meta['source_commit'] = 'b' * 40
            manifest.write_text(json.dumps(meta))
            with self.assertRaisesRegex(ValueError, 'provenance'):
                stage_native(work, work / 'native', version, targets)


if __name__ == '__main__':
    unittest.main()
