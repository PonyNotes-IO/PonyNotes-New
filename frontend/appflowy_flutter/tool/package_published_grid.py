#!/usr/bin/env python3
"""Package the Flutter share renderer for ruoyi-admin's static/s/grid-editor/v2."""
import argparse
import base64
import gzip
import hashlib
import json
import shutil
from pathlib import Path

import brotli
from fontTools import subset
from fontTools.ttLib import TTFont


def fingerprint(files: list[Path]) -> str:
    digest = hashlib.sha256()
    for path in files:
        with path.open('rb') as source:
            digest.update(hashlib.file_digest(source, 'sha256').digest())
    return digest.hexdigest()[:16]


def save_subset(source: Path, chars: set[int], temp: Path) -> str:
    with TTFont(source, recalcTimestamp=False) as font:
        subsetter = subset.Subsetter(options=subset.Options(hinting=False))
        subsetter.populate(unicodes=chars)
        subsetter.subset(font)
        assert font.getBestCmap().keys() == chars, 'Incomplete share font subset'
        font.save(temp)
    dest = temp.with_stem(f'{temp.stem}-{fingerprint([temp])}')
    temp.replace(dest)
    return f'fonts/{dest.name}'


def package_fonts(assets: Path, output: Path, family: dict) -> dict:
    # GB 2312 level 1 plus punctuation, kana, Latin, and the renderer's own labels.
    common = {ord(bytes([row, col]).decode('gb2312'))
              for row in range(0xb0, 0xd8) for col in range(0xa1, 0xff)
              if (row, col) <= (0xd7, 0xf9)}
    lib = Path(__file__).resolve().parents[1] / 'lib'
    for source in (lib / 'plugins').rglob('published*.dart'):
        common.update(map(ord, source.read_text(encoding='utf-8')))
    common.update(map(ord, (lib / 'published_grid_web.dart').read_text(encoding='utf-8')))
    regular = next(face for face in family['fonts'] if face['weight'] == 400)
    full = assets / regular['asset']
    fonts_dir = output / 'fonts'
    fonts_dir.mkdir(parents=True, exist_ok=True)
    with TTFont(full) as font:
        coverage = set(font.getBestCmap())
    common.update(c for c in coverage if c < 0x3400 or 0xfe00 <= c <= 0xffff)
    common &= coverage
    for face in family['fonts']:
        face['asset'] = save_subset(assets / face['asset'], common,
                                    fonts_dir / f'SourceHanSansCN-{face["weight"]}.otf')

    # A rare character should cost one small fallback, not the whole CJK font.
    shift = 9
    extra = bytearray(max(coverage) // 8 + 1)
    chunks: dict[int, set[int]] = {}
    for code in coverage - common:
        extra[code // 8] |= 1 << (code % 8)
        chunks.setdefault(code >> shift, set()).add(code)
    fallback = [None] * ((max(coverage) >> shift) + 1)
    for page, chars in sorted(chunks.items()):
        fallback[page] = save_subset(full, chars, fonts_dir / f'SourceHanSansCN-fallback-{page}.otf')
    return {'extraGlyphs': base64.b64encode(extra).decode('ascii'),
            'fallbackFonts': fallback, 'fallbackPageShift': shift}


def compress(path: Path) -> None:
    data = path.read_bytes()
    path.with_suffix(path.suffix + '.br').write_bytes(brotli.compress(data, quality=8))
    path.with_suffix(path.suffix + '.gz').write_bytes(gzip.compress(data, compresslevel=9, mtime=0))


def package(build: Path, target: Path) -> None:
    assets = build / 'assets'
    fonts = [
        family for family in json.loads((assets / 'FontManifest.json').read_bytes())
        if family['family'] in {'MaterialIcons', 'SourceHanSansCN', 'RobotoMono'}
    ]
    han = next(family for family in fonts if family['family'] == 'SourceHanSansCN')
    font_config = package_fonts(assets, target / 'assets', han)
    # Suppress Flutter's remote Roboto default; the reader uses local Source Han.
    fonts.append({'family': 'Roboto', 'fonts': []})
    main = build / 'main.dart.js'
    script = f'main-{fingerprint([main])}.dart.js'
    shutil.copyfile(main, target / script)
    compress(target / script)
    for asset in [*(face['asset'] for face in han['fonts']),
                  *(path for path in font_config['fallbackFonts'] if path)]:
        compress(target / 'assets' / asset)
    engine = build / 'canvaskit'
    binaries = [engine / variant / f'canvaskit.{ext}'
                for variant in ('', 'chromium') for ext in ('js', 'wasm')]
    engine_path = 'canvaskit-' + fingerprint(binaries)
    for file in binaries:
        dest = target / engine_path / file.relative_to(engine)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(file, dest)
        compress(dest)
    config = {'script': script, 'engine': engine_path, **font_config,
              'fonts': [face['asset'] for face in han['fonts']]}
    bootstrap = (build / 'flutter_bootstrap.js').read_bytes()
    (target / 'flutter_bootstrap.js').write_bytes(
        f'window.ponyShareAssets={json.dumps(config)};\n'.encode('ascii') + bootstrap)
    files = [
        'assets/AssetManifest.bin.json', 'assets/NOTICES',
        'assets/assets/source_han_sans_cn/LICENSE.txt',
        'assets/packages/fluttertoast/assets/toastify.css',
        'assets/packages/fluttertoast/assets/toastify.js',
        'assets/packages/wakelock_plus/assets/no_sleep.js',
    ]
    files += [f'assets/{font["asset"]}' for family in fonts if family is not han for font in family['fonts']]
    files += [str(file.relative_to(build)) for file in
              (assets / 'packages/appflowy_editor/assets/images').rglob('*.svg')]
    files += [f'assets/assets/flowy_icons/16x/{name}.svg' for name in (
        'text', 'single_select', 'multiselect', 'checkbox', 'check_filled', 'uncheck',
        'm_todo_list_checked', 'm_todo_list_unchecked', 'bulleted_list_icon_1',
        'bulleted_list_icon_2', 'bulleted_list_icon_3',
    )]
    for name in files:
        dest = target / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(build / name, dest)
    (target / 'assets/FontManifest.json').write_text(json.dumps(fonts), encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('flutter_build', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    package(args.flutter_build, args.output)
