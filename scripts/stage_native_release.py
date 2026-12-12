"""Stage only the pinned native inputs consumed by a build, from a single release."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import zipfile

REPOSITORY = 'acking-you/proxy-everything'
WINDOWS = {'x86_64-pc-windows-msvc': {
    name: f'windows/x64/{name}' for name in (
        'http_proxy.dll', 'wintun.dll', 'cipherrelay-updater.exe', 'cipherrelay-app-launcher.exe'
    )
}}
DESKTOP = {
    **WINDOWS,
    'x86_64-unknown-linux-gnu': {'libhttp_proxy.so': 'linux/x64/libhttp_proxy.so'},
    **{target: {
        'libhttp_proxy.dylib': f'macos/libhttp_proxy-{target}.dylib',
        'http-proxy-tun-helper': f'macos/http-proxy-tun-helper-{target}',
        'cipherrelay-app-launcher': f'macos/cipherrelay-app-launcher-{target}',
    } for target in ('aarch64-apple-darwin', 'x86_64-apple-darwin')},
}
ANDROID = {
    target: {'libhttp_proxy.so': f'android/{abi}/libhttp_proxy.so'}
    for target, abi in (
        ('aarch64-linux-android', 'arm64-v8a'),
        ('armv7-linux-androideabi', 'armeabi-v7a'),
        ('x86_64-linux-android', 'x86_64'),
    )
}
BUILDS = {'windows': WINDOWS, 'desktop': DESKTOP, 'android': ANDROID}


def archive_name(version, target):
    suffix = 'zip' if 'windows' in target else 'tar.gz'
    return f'libhttp_proxy-{version}-{target}.{suffix}'


def member(archive, name):
    if isinstance(archive, zipfile.ZipFile):
        return archive.read(name)
    info = archive.getmember(name)
    if not info.isfile():
        raise ValueError(f'Expected a regular file for {name}')
    return archive.extractfile(info).read()


def stage(work, output, version, targets):
    manifest = work / 'release-manifest.json'
    meta = json.loads(manifest.read_bytes())
    source = meta['source_commit']
    if meta['version'] != version or not re.fullmatch('[0-9a-f]{40}', source):
        raise ValueError('Unexpected native release version or source commit')
    sums = [line.split() for line in (work / 'SHA256SUMS').read_text().splitlines() if line]
    for target, files in targets.items():
        name = archive_name(version, target)
        archive = work / name
        with archive.open('rb') as stream:
            digest = hashlib.file_digest(stream, 'sha256').hexdigest()
        rows = [row for row in meta['assets'] if row['name'] == name]
        if (len(rows) != 1 or rows[0]['target'] != target or rows[0]['component'] != 'libhttp_proxy'
                or rows[0]['size'] != archive.stat().st_size or rows[0]['sha256'] != digest
                or [sha for sha, path in sums if path.lstrip('*') == name] != [digest]):
            raise ValueError(f'Missing, ambiguous or mismatched checksum for {name}')
        prefix = f'libhttp_proxy-{version}-{target}/'
        with (zipfile.ZipFile(archive) if name.endswith('.zip') else tarfile.open(archive)) as bundle:
            if json.loads(member(bundle, prefix + 'build-info.json')) != {
                'version': version, 'target': target, 'component': 'libhttp_proxy', 'source_commit': source,
            }:
                raise ValueError(f'Build provenance mismatch for {name}')
            for filename, destination in files.items():
                data = member(bundle, prefix + filename)
                if not data:
                    raise ValueError(f'Empty {filename} in {name}')
                path = output / destination
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)
        print(f'Verified {name} at {source}')
    shutil.copyfile(manifest, output / 'native-release-manifest.json')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('build', choices=BUILDS)
    parser.add_argument('version')
    args = parser.parse_args()
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', args.version):
        parser.error('Expected a native release version such as 0.7.0')
    targets = BUILDS[args.build]
    with tempfile.TemporaryDirectory() as temp:
        command = ['gh', 'release', 'download', args.version, '--repo', REPOSITORY, '--dir', temp,
                   '-p', 'release-manifest.json', '-p', 'SHA256SUMS']
        for target in targets:
            command.extend(['-p', archive_name(args.version, target)])
        subprocess.run(command, check=True)
        stage(Path(temp), Path('native'), args.version, targets)
