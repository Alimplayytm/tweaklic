"""Generate an offline WKWebView panel; no runtime CDN/analysis requests."""
import base64
import hashlib
import json
from pathlib import Path
import urllib.request
import urllib.error

ROOT = Path(__file__).resolve().parents[1]
ASSETS = {
    'stockfish.js': (
        'https://cdn.jsdelivr.net/npm/stockfish@19.0.1/bin/stockfish-19-lite-single.js',
        'ccb130d7ff29408531c47d859a49f91d59d4f482d05a53eb1a3231a4f624c91a'),
    'stockfish.wasm': (
        'https://cdn.jsdelivr.net/npm/stockfish@19.0.1/bin/stockfish-19-lite-single.wasm',
        'ee4f115bdb2d32cadf96cada104a05b5ec257d7ad6f57582190b49bc71f096de'),
    'chess.cjs': (
        'https://cdn.jsdelivr.net/npm/chess.js@1.4.0/dist/cjs/chess.js',
        'ccf63ba6a6023ccebc8c110361361b8e14f85d40b556eff387baa8ede4fdd21f'),
}


def download(url):
    urls = [url]
    if url.startswith('https://cdn.jsdelivr.net/npm/'):
        urls.append(url.replace('https://cdn.jsdelivr.net/npm/', 'https://unpkg.com/'))
    errors = []
    for address in urls:
        try:
            request = urllib.request.Request(address, headers={'User-Agent': 'ChessHints-build/1.0'})
            with urllib.request.urlopen(request, timeout=90) as response:
                return response.read()
        except (OSError, urllib.error.URLError) as error:
            errors.append(f'{address}: {error}')
    raise RuntimeError('\n'.join(errors))


def prepare():
    cache = ROOT / 'build' / 'assets'
    bundle = ROOT / 'build' / 'ChessHints.bundle'
    cache.mkdir(parents=True, exist_ok=True)
    bundle.mkdir(parents=True, exist_ok=True)
    values = {}
    for name, (url, digest) in ASSETS.items():
        path = cache / name
        data = path.read_bytes() if path.exists() else download(url)
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError(f'Checksum mismatch: {name}. Remove only {path} and retry.')
        if not path.exists():
            path.write_bytes(data)
        values[name] = data
        print(f'Verified {name}: {len(data)} bytes')
    replacements = {
        '/*__CHESS__*/': 'const ChessModule = (() => { const exports = {};\n' +
            values['chess.cjs'].decode() + '\nreturn exports; })();',
        '/*__CORE__*/': (ROOT / 'Web/core.js').read_text(encoding='utf-8'),
        '/*__ENGINE_JS__*/': json.dumps(values['stockfish.js'].decode()).replace('<', '\\u003c'),
        '/*__ENGINE_WASM__*/': json.dumps(base64.b64encode(values['stockfish.wasm']).decode()),
        '/*__PANEL_JS__*/': (ROOT / 'Web/panel.js').read_text(encoding='utf-8'),
    }
    html = (ROOT / 'Web/panel.html').read_text(encoding='utf-8')
    for marker, value in replacements.items():
        if html.count(marker) != 1:
            raise ValueError(f'Missing or duplicate template marker {marker}')
        html = html.replace(marker, value)
    (bundle / 'panel.html').write_text(html, encoding='utf-8')
    licenses = {
        'LICENSE-chess-js.txt': 'https://cdn.jsdelivr.net/npm/chess.js@1.4.0/LICENSE',
        'LICENSE-stockfish.txt': 'https://raw.githubusercontent.com/nmrugg/stockfish.js/0d5dd7944f88c817c07a26bc4fb1905d5f9c46d6/Copying.txt',
    }
    for name, url in licenses.items():
        path = bundle / name
        if not path.exists():
            path.write_bytes(download(url))
    (bundle / 'SOURCES.txt').write_text(
        'AI-assisted integration: OpenCode / GPT-6.1 Sol.\n'
        'chess.js 1.4.0: https://github.com/jhlywa/chess.js/tree/v1.4.0 (BSD-2-Clause)\n'
        'Stockfish.js npm stockfish@19.0.1 (GPL-3.0):\n'
        'https://www.npmjs.com/package/stockfish/v/19.0.1\n'
        'https://github.com/nmrugg/stockfish.js/tree/v19.0.1\n'
        'Source commit: 0d5dd7944f88c817c07a26bc4fb1905d5f9c46d6\n'
        'Keep notices. Before redistributing engine binaries, provide the exact\n'
        'corresponding engine source and build scripts as required by GPLv3.\n',
        encoding='utf-8')
    print(f'Generated {bundle / "panel.html"}')


if __name__ == '__main__':
    prepare()
