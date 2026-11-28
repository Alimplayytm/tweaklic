"""Patch a COPY of Chess.app with insert_dylib on macOS, then create an unsigned IPA."""
import argparse
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
LOAD_PATH = '@executable_path/Frameworks/ChessHints.dylib'


def check_binary(path, *, patched=False):
    data = path.read_bytes()
    if len(data) < 32 or struct.unpack_from('<I', data)[0] != 0xfeedfacf:
        raise ValueError('Expected thin ARM64 Mach-O')
    if struct.unpack_from('<I', data, 4)[0] != 0x100000c:
        raise ValueError('Expected ARM64')
    offset = 32
    commands = []
    loaded = False
    for _ in range(struct.unpack_from('<I', data, 16)[0]):
        command, size = struct.unpack_from('<II', data, offset)
        if size < 8 or offset + size > len(data):
            raise ValueError('Invalid load command')
        if command in (0x21, 0x2c) and struct.unpack_from('<I', data, offset + 16)[0] != 0:
            raise ValueError('Encrypted executable: use an authorized decrypted copy')
        if command == 0xc:
            name_offset = struct.unpack_from('<I', data, offset + 8)[0]
            name = data[offset + name_offset:offset + size].split(b'\0')[0]
            loaded |= name == LOAD_PATH.encode()
        commands.append((command, size))
        offset += size
    if loaded != patched:
        raise ValueError('Library load command missing' if patched else 'Already contains ChessHints')
    if not patched:
        # insert_dylib --all-yes would otherwise approve overwriting section data.
        # Its signature stripping only frees the last load command.
        freed = commands[-1][1] if commands and commands[-1][0] == 0x1d else 0
        needed = 24 + ((len(LOAD_PATH.encode()) // 8 + 1) * 8)
        extra = max(0, needed - freed)
        if any(data[offset:offset + extra]) or offset + extra > len(data):
            raise ValueError('Not enough empty header padding for safe dylib insertion')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, required=True, help='Path to original Chess.app')
    parser.add_argument('--insert-dylib', required=True, help='Path to tyilo/insert_dylib executable')
    parser.add_argument('--output', type=Path, default=ROOT / 'build/Chess-Hints-unsigned.ipa')
    parser.add_argument('--strip-extensions', action='store_true',
                        help='Remove PlugIns and Watch from the output COPY for simpler AltStore signing')
    args = parser.parse_args()
    app = args.app.resolve()
    output = args.output.resolve()
    if output.exists():
        raise ValueError(f'Refusing to overwrite {output}')
    check_binary(app / 'Chess')
    dylib = ROOT / 'build/ChessHints.dylib'
    bundle = ROOT / 'build/ChessHints.bundle'
    if not dylib.is_file() or not (bundle / 'panel.html').is_file():
        raise ValueError('Run make first')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='chess-hints-') as temp:
        staging = Path(temp)
        target = staging / 'Payload/Chess.app'
        shutil.copytree(app, target, symlinks=True)
        (target / 'Frameworks').mkdir(exist_ok=True)
        shutil.copy2(dylib, target / 'Frameworks/ChessHints.dylib')
        shutil.copytree(bundle, target / 'ChessHints.bundle')
        if (target / '_CodeSignature').exists():
            shutil.rmtree(target / '_CodeSignature')
        if args.strip_extensions:
            for name in ('PlugIns', 'Watch'):
                if (target / name).exists():
                    shutil.rmtree(target / name)
        subprocess.run([args.insert_dylib, '--all-yes', '--inplace', '--strip-codesig',
                        LOAD_PATH, str(target / 'Chess')],
                       check=True)
        check_binary(target / 'Chess', patched=True)
        # The original app is never touched. AltStore performs final signing.
        with zipfile.ZipFile(output, 'x', compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            for path in sorted(staging.rglob('*')):
                if path.is_file():
                    archive.write(path, path.relative_to(staging))
    print(f'Unsigned IPA: {output}\nInstall/resign using AltStore. Device testing is required.')


if __name__ == '__main__':
    main()
