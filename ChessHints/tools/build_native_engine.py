"""Compile pinned Stockfish 19 Lite as a hidden in-process native library."""
import argparse
import concurrent.futures
import hashlib
import io
import platform
from pathlib import Path
import struct
import subprocess
import tarfile

from prepare_assets import ROOT, ASSETS, download

COMMIT = '0d5dd7944f88c817c07a26bc4fb1905d5f9c46d6'
SOURCE_HASH = 'e5289a920554bf0069a6601c228e81d957c00522bb31c4343588dc5d7d251879'
NET_HASH = '61e7af4bb97d51eeeb25d322916f86513b5cd3a827ce189c98c6e31946f99e5b'
NET_SIZE = 1166381


def verified(path, url, digest):
    data = path.read_bytes() if path.exists() else download(url)
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f'Checksum mismatch: {path.name}')
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    return data


def network_from_wasm(data):
    # Reconstruct active data segments (the linker omits zero-filled regions).
    # No WASM execution, runtime network fetch, or guessed weights are involved.
    def leb(offset, signed=False):
        value = shift = 0
        while True:
            byte = data[offset]
            offset += 1
            value |= (byte & 127) << shift
            shift += 7
            if not byte & 128:
                break
        if signed and byte & 64:
            value -= 1 << shift
        return value, offset

    offset = 8
    parts = []
    while offset < len(data):
        section = data[offset]
        length, offset = leb(offset + 1)
        end = offset + length
        if section == 11:
            count, offset = leb(offset)
            for _ in range(count):
                flags, offset = leb(offset)
                if flags == 2:
                    memory, offset = leb(offset)
                    if memory:
                        raise ValueError('Unknown WASM memory')
                if flags not in (0, 2) or data[offset] != 0x41:
                    raise ValueError('Unsupported WASM data segment')
                address, offset = leb(offset + 1, True)
                if data[offset] != 0x0b or address < 0:
                    raise ValueError('Invalid WASM data initializer')
                length, offset = leb(offset + 1)
                parts.append((address, data[offset:offset + length]))
                offset += length
        offset = end
    memory = bytearray(max(address + len(part) for address, part in parts))
    for address, part in parts:
        memory[address:address + len(part)] = part
    marker = struct.pack('<I', 0x6a448afa)
    offset = memory.find(marker)
    while offset >= 0:
        net = bytes(memory[offset:offset + NET_SIZE])
        if hashlib.sha256(net).hexdigest() == NET_HASH:
            return net
        offset = memory.find(marker, offset + 1)
    raise ValueError('Exact Lite NNUE network not found in verified WASM data')


def build(target):
    assets = ROOT / 'build/assets'
    assets.mkdir(parents=True, exist_ok=True)
    tar = verified(assets / 'stockfish-source.tar.gz',
                   f'https://codeload.github.com/nmrugg/stockfish.js/tar.gz/{COMMIT}', SOURCE_HASH)
    wasm_url, wasm_hash = ASSETS['stockfish.wasm']
    wasm = verified(assets / 'stockfish.wasm', wasm_url, wasm_hash)
    source_root = ROOT / 'build/stockfish-source'
    if not source_root.exists():
        with tarfile.open(fileobj=io.BytesIO(tar), mode='r:gz') as archive:
            archive.extractall(source_root, filter='data')
    source = source_root / f'stockfish.js-{COMMIT}/src'
    net = source / 'nn-61e7af4bb97d.nnue'
    net.write_bytes(network_from_wasm(wasm))
    # A host application must never be terminated for an engine setup error.
    # Surface failed verification to our bridge as an ordinary error instead.
    network_cpp = source / 'nnue/network.cpp'
    text = network_cpp.read_text()
    old = 'exit(EXIT_FAILURE);'
    replacement = 'throw std::runtime_error("Native NNUE network validation failed");'
    if old in text:
        if text.count(old) != 1:
            raise ValueError('Unexpected upstream verification implementation')
        network_cpp.write_text('#include <stdexcept>\n' + text.replace(old, replacement))
    elif replacement not in text:
        raise ValueError('Upstream network safety patch missing')

    sdk_name = 'iphoneos' if target == 'ios' else 'macosx'
    sdk = subprocess.check_output(['xcrun', '--sdk', sdk_name, '--show-sdk-path'], text=True).strip()
    compiler = subprocess.check_output(['xcrun', '--find', 'clang++'], text=True).strip()
    out = ROOT / f'build/native-{target}'
    out.mkdir(exist_ok=True)
    arm = target == 'ios' or platform.machine() == 'arm64'
    flags = ['-isysroot', sdk, '-std=c++17', '-O2', '-DNDEBUG', '-DIS_64BIT',
             '-DUSE_LITE_NET', '-fvisibility=hidden', '-fvisibility-inlines-hidden',
             '-pthread', '-I', str(source)]
    if arm:
        flags += ['-DUSE_NEON=8', '-DUSE_POPCNT']
    if target == 'ios':
        flags += ['-target', 'arm64-apple-ios17.0']
    sources = [p for p in source.glob('*.cpp') if p.name not in ('main.cpp', 'glue.cpp')]
    sources += [source / name for name in (
        'syzygy/tbprobe.cpp', 'nnue/nnue_accumulator.cpp', 'nnue/nnue_misc.cpp',
        'nnue/network.cpp', 'nnue/features/p_hm.cpp')]
    sources.append(ROOT / 'Sources/StockfishAPI.cpp')

    def compile_one(path):
        obj = out / (path.stem + '.o')
        subprocess.run([compiler, *flags, '-c', str(path), '-o', str(obj)], cwd=source, check=True)
        return obj

    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        objects = list(pool.map(compile_one, sources))
    library = out / 'libStockfishLite.a'
    subprocess.run(['xcrun', 'libtool', '-static', '-o', str(library),
                    *map(str, objects)], check=True)
    print('Native library:', library, '| NNUE SHA256:', NET_HASH)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--target', choices=['ios', 'macos'], default='ios')
    build(parser.parse_args().target)
